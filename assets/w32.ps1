#requires -Version 5.1
<#
    w32.ps1 - small, reusable Win32 input / window / screenshot helpers.

    Dot-source this file in a High-integrity PowerShell process when driving a
    High-integrity desktop window. With a Medium-integrity process, window
    inspection and CUA screenshots may still work, but SetCursorPos / input is
    blocked by Windows UIPI. No game file is read or modified by this script.

    Functions:
      Get-YhWindows / Get-YhWindow / Get-YhForeground
      Set-YhForeground           Alt-tap then SetForegroundWindow, verified
      Invoke-YhClick             physical screen pixel click
      Send-YhKey                 virtual-key tap, e.g. -Name Escape
      Save-YhScreenshot          exact physical pixels of a window or screen
#>

if (-not ('YihuanW32' -as [type])) {
    $yhNativeSource = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public sealed class YihuanWindowInfo
{
    public long Hwnd { get; set; }
    public int Pid { get; set; }
    public string ProcessName { get; set; }
    public string Title { get; set; }
    public string ClassName { get; set; }
    public int Left { get; set; }
    public int Top { get; set; }
    public int Width { get; set; }
    public int Height { get; set; }
    public int ClientLeft { get; set; }
    public int ClientTop { get; set; }
    public int ClientWidth { get; set; }
    public int ClientHeight { get; set; }
    public bool IsForeground { get; set; }
    public bool IsMinimized { get; set; }
}

public static class YihuanW32
{
    private const byte VK_MENU = 0x12;
    private const uint KEYEVENTF_KEYUP = 0x0002;
    private const uint MOUSEEVENTF_MOVE = 0x0001;
    private const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
    private const uint MOUSEEVENTF_LEFTUP = 0x0004;
    private const uint MOUSEEVENTF_WHEEL = 0x0800;

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X, Y; }

    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int maxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextLength(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr hWnd, StringBuilder name, int maxCount);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hWnd, ref POINT point);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int command);
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out POINT point);
    [DllImport("user32.dll")] private static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extraInfo);
    [DllImport("user32.dll")] private static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extraInfo);
    [DllImport("user32.dll")] private static extern uint MapVirtualKey(uint code, uint mapType);
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    public static string EnableDpiAwareness()
    {
        try
        {
            if (SetProcessDpiAwarenessContext(new IntPtr(-4))) return "PerMonitorV2";
        }
        catch (EntryPointNotFoundException) { }
        catch (DllNotFoundException) { }
        try
        {
            if (SetProcessDPIAware()) return "SystemAware";
        }
        catch (EntryPointNotFoundException) { }
        return "UnchangedOrAlreadySet";
    }

    public static int ScreenWidth() { return GetSystemMetrics(0); }
    public static int ScreenHeight() { return GetSystemMetrics(1); }

    public static long GetForegroundHandle()
    {
        return GetForegroundWindow().ToInt64();
    }

    public static YihuanWindowInfo[] GetWindows()
    {
        List<YihuanWindowInfo> list = new List<YihuanWindowInfo>();
        IntPtr foreground = GetForegroundWindow();
        EnumWindows(delegate(IntPtr hWnd, IntPtr unused)
        {
            if (!IsWindowVisible(hWnd)) return true;
            RECT bounds;
            if (!GetWindowRect(hWnd, out bounds)) return true;
            if (bounds.Right - bounds.Left < 2 || bounds.Bottom - bounds.Top < 2) return true;
            list.Add(DescribeInternal(hWnd, foreground));
            return true;
        }, IntPtr.Zero);
        return list.ToArray();
    }

    public static YihuanWindowInfo DescribeWindow(long handle)
    {
        IntPtr hWnd = new IntPtr(handle);
        if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return null;
        return DescribeInternal(hWnd, GetForegroundWindow());
    }

    private static YihuanWindowInfo DescribeInternal(IntPtr hWnd, IntPtr foreground)
    {
        YihuanWindowInfo info = new YihuanWindowInfo();
        info.Hwnd = hWnd.ToInt64();
        uint pid;
        GetWindowThreadProcessId(hWnd, out pid);
        info.Pid = (int)pid;
        try { info.ProcessName = Process.GetProcessById((int)pid).ProcessName; }
        catch { info.ProcessName = ""; }
        int length = GetWindowTextLength(hWnd);
        StringBuilder text = new StringBuilder(length + 2);
        GetWindowText(hWnd, text, text.Capacity);
        info.Title = text.ToString();
        StringBuilder cls = new StringBuilder(260);
        GetClassName(hWnd, cls, cls.Capacity);
        info.ClassName = cls.ToString();
        RECT bounds;
        GetWindowRect(hWnd, out bounds);
        info.Left = bounds.Left;
        info.Top = bounds.Top;
        info.Width = bounds.Right - bounds.Left;
        info.Height = bounds.Bottom - bounds.Top;
        RECT client;
        GetClientRect(hWnd, out client);
        info.ClientWidth = client.Right - client.Left;
        info.ClientHeight = client.Bottom - client.Top;
        POINT origin = new POINT();
        ClientToScreen(hWnd, ref origin);
        info.ClientLeft = origin.X;
        info.ClientTop = origin.Y;
        info.IsForeground = (hWnd == foreground);
        info.IsMinimized = IsIconic(hWnd);
        return info;
    }

    private static void TapAlt()
    {
        byte scan = (byte)MapVirtualKey(VK_MENU, 0);
        keybd_event(VK_MENU, scan, 0, UIntPtr.Zero);
        Thread.Sleep(45);
        keybd_event(VK_MENU, scan, KEYEVENTF_KEYUP, UIntPtr.Zero);
        Thread.Sleep(45);
    }

    public static bool FocusWindow(IntPtr hWnd)
    {
        if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
        if (IsIconic(hWnd)) ShowWindow(hWnd, 9);
        if (GetForegroundWindow() == hWnd) return true;
        for (int attempt = 0; attempt < 4; attempt++)
        {
            // A synthetic Alt key-up clears the foreground lock for the caller.
            TapAlt();
            SetForegroundWindow(hWnd);
            BringWindowToTop(hWnd);
            Thread.Sleep(180);
            if (GetForegroundWindow() == hWnd) return true;
        }
        return GetForegroundWindow() == hWnd;
    }

    public static bool Click(int x, int y, int holdMs, int settleMs)
    {
        if (!SetCursorPos(x, y)) return false;
        Thread.Sleep(Math.Max(0, settleMs));
        POINT actual;
        if (!GetCursorPos(out actual) || actual.X != x || actual.Y != y) return false;
        // A relative move after SetCursorPos also wakes apps that ignore the latter.
        mouse_event(MOUSEEVENTF_MOVE, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(35);
        mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(Math.Max(25, holdMs));
        mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(90);
        return true;
    }

    public static bool Wheel(int x, int y, int delta, int settleMs)
    {
        if (!SetCursorPos(x, y)) return false;
        Thread.Sleep(90);
        POINT actual;
        if (!GetCursorPos(out actual) || actual.X != x || actual.Y != y) return false;
        // Wake apps that only update their hover target after a mouse move.
        mouse_event(MOUSEEVENTF_MOVE, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(45);
        // Positive delta scrolls up / toward earlier items; negative goes down.
        mouse_event(MOUSEEVENTF_WHEEL, 0, 0, unchecked((uint)delta), UIntPtr.Zero);
        Thread.Sleep(Math.Max(0, settleMs));
        return true;
    }

    public static bool PressVirtualKey(byte virtualKey, int holdMs)
    {
        if (virtualKey == 0) return false;
        byte scan = (byte)MapVirtualKey(virtualKey, 0);
        keybd_event(virtualKey, scan, 0, UIntPtr.Zero);
        Thread.Sleep(Math.Max(30, holdMs));
        keybd_event(virtualKey, scan, KEYEVENTF_KEYUP, UIntPtr.Zero);
        Thread.Sleep(90);
        return true;
    }
}
'@
    Add-Type -TypeDefinition $yhNativeSource -Language CSharp
}

[void][YihuanW32]::EnableDpiAwareness()

function Get-YhWindows {
    [CmdletBinding()]
    param()
    [YihuanW32]::GetWindows()
}

function Get-YhForeground {
    [CmdletBinding()]
    param()
    $handle = [YihuanW32]::GetForegroundHandle()
    if ($handle -eq 0) { return $null }
    [YihuanW32]::DescribeWindow($handle)
}

function Get-YhWindow {
    [CmdletBinding()]
    param(
        [long]$Hwnd = 0,
        [string]$ProcessName = '',
        [string]$TitleContains = ''
    )
    if ($Hwnd -ne 0) { return [YihuanW32]::DescribeWindow($Hwnd) }
    $windows = @([YihuanW32]::GetWindows() | Where-Object {
        ($PSBoundParameters.ContainsKey('ProcessName') -eq $false -or $_.ProcessName -ieq $ProcessName) -and
        ($TitleContains -eq '' -or $_.Title.IndexOf($TitleContains, [StringComparison]::OrdinalIgnoreCase) -ge 0)
    })
    if ($windows.Count -eq 0) { return $null }
    if ($ProcessName -ne '' -or $TitleContains -ne '') {
        return ($windows | Sort-Object @{ Expression = { $_.Width * $_.Height }; Descending = $true } | Select-Object -First 1)
    }
    return $windows
}

function Set-YhForeground {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][long]$Hwnd, [int]$Attempts = 1)
    if ([YihuanW32]::FocusWindow([IntPtr]$Hwnd)) { return $true }
    for ($i = 1; $i -lt $Attempts; $i++) {
        Start-Sleep -Milliseconds 250
        if ([YihuanW32]::FocusWindow([IntPtr]$Hwnd)) { return $true }
    }
    return $false
}

function Invoke-YhClick {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int]$X,
        [Parameter(Mandatory = $true)][int]$Y,
        [long]$Hwnd = 0,
        [int]$HoldMs = 90,
        [int]$SettleMs = 130
    )
    if ($Hwnd -ne 0 -and -not (Set-YhForeground -Hwnd $Hwnd)) {
        throw "Could not make window $Hwnd foreground before click."
    }
    if (-not [YihuanW32]::Click($X, $Y, $HoldMs, $SettleMs)) {
        throw "SetCursorPos/GetCursorPos verification failed at physical pixel ($X,$Y). Is this process elevated and the desktop unlocked?"
    }
}

function Invoke-YhWheel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int]$X,
        [Parameter(Mandatory = $true)][int]$Y,
        [Parameter(Mandatory = $true)][int]$Delta,
        [long]$Hwnd = 0,
        [int]$SettleMs = 160
    )
    if ($Hwnd -ne 0 -and -not (Set-YhForeground -Hwnd $Hwnd)) {
        throw "Could not make window $Hwnd foreground before wheel input."
    }
    if (-not [YihuanW32]::Wheel($X, $Y, $Delta, $SettleMs)) {
        throw "SetCursorPos/GetCursorPos verification failed at physical pixel ($X,$Y). Is this process elevated and the desktop unlocked?"
    }
}

function Send-YhKey {
    [CmdletBinding()]
    param(
        [long]$Hwnd = 0,
        [string]$Name = 'Escape',
        [byte]$VirtualKey = 0,
        [int]$HoldMs = 90
    )
    $keys = @{
        'Escape' = 0x1B; 'Esc' = 0x1B; 'Enter' = 0x0D; 'Space' = 0x20
        'Tab' = 0x09; 'Alt' = 0x12; 'F4' = 0x73; 'Home' = 0x24
        'Left' = 0x25; 'Up' = 0x26; 'Right' = 0x27; 'Down' = 0x28
    }
    if ($VirtualKey -eq 0) {
        if (-not $keys.ContainsKey($Name)) { throw "Unknown key name '$Name'; pass -VirtualKey for other keys." }
        $VirtualKey = [byte]$keys[$Name]
    }
    if ($Hwnd -ne 0 -and -not (Set-YhForeground -Hwnd $Hwnd)) {
        throw "Could not make window $Hwnd foreground before key."
    }
    if (-not [YihuanW32]::PressVirtualKey($VirtualKey, $HoldMs)) {
        throw "keybd_event failed for virtual key $VirtualKey."
    }
}

function Save-YhScreenshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [long]$Hwnd = 0,
        [switch]$FullScreen
    )
    Add-Type -AssemblyName System.Drawing
    $resolved = [IO.Path]::GetFullPath($Path)
    $parent = Split-Path -Parent $resolved
    if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $parent -Force)
    }
    if ($FullScreen -or $Hwnd -eq 0) {
        $left = 0; $top = 0
        $width = [YihuanW32]::ScreenWidth(); $height = [YihuanW32]::ScreenHeight()
    } else {
        $info = [YihuanW32]::DescribeWindow($Hwnd)
        if ($null -eq $info) { throw "Window $Hwnd no longer exists." }
        if ($info.IsMinimized) { throw "Window $Hwnd is minimized; restore/focus it before capture." }
        $left = $info.Left; $top = $info.Top; $width = $info.Width; $height = $info.Height
    }
    if ($width -le 0 -or $height -le 0) { throw "Invalid capture bounds ${width}x${height}." }
    $bitmap = New-Object System.Drawing.Bitmap($width, $height, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = $null
    try {
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.CopyFromScreen($left, $top, 0, 0, (New-Object System.Drawing.Size($width, $height)), [System.Drawing.CopyPixelOperation]::SourceCopy)
        $bitmap.Save($resolved, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        if ($null -ne $graphics) { $graphics.Dispose() }
        $bitmap.Dispose()
    }
    [pscustomobject]@{
        Path = $resolved; Width = $width; Height = $height; Left = $left; Top = $top
        ForegroundHwnd = [YihuanW32]::GetForegroundHandle()
        CapturedUtc = [DateTime]::UtcNow.ToString('o')
    }
}
