/**
 * Host half of the Yihuan monthly-card bundle.
 *
 * It registers one global runtime skill with DSH's skill registry. The body is
 * read from this package's assets directory on each registration, so a profile
 * recomposition sees edits to the manual without restarting DSH. That
 * directory is also the skill's resource base for the PowerShell helpers. No
 * game process, account data, network endpoint, or file outside this package
 * is touched here.
 */
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const skillBodyUrl = new URL('./assets/SKILL.md', import.meta.url)
const assetsDir = fileURLToPath(new URL('./assets', import.meta.url))

export const name = 'yihuan-monthly-card'
export const inject = ['skills']

const skill = Object.freeze({
  name: 'yihuan-monthly-card',
  description: '《异环》月卡（异晶开采凭证）每日登录奖励的 Windows 实操手册：从启动器进入游戏、核验领取凭证、按请求退出并清理；也适用于排查启动器/游戏窗口无法接收输入，并附带可复用的 UAC 提权输入脚本。',
  whenToUse: '当用户要求领取《异环》月卡/异晶开采凭证的每日登录奖励、复现该登录流程，或排查启动器/游戏窗口无法接收输入时加载。若用户说明今天已经领取过，只可用于解释、记录或插件开发，不要再次领奖。',
  source: 'custom',
  provider: 'yihuan-monthly-card',
  resourceBase: { kind: 'directory', path: assetsDir },
  metadata: Object.freeze({ version: '1.0.0', platform: 'win32' }),
})

/**
 * Cordis effect: registration lands in the Host root's global skill layer and
 * the returned disposer removes it and invalidates skill catalogs on unload.
 */
export function apply(ctx) {
  return ctx.skills.register({
    ...skill,
    content: readFileSync(skillBodyUrl, 'utf8'),
  })
}
