/**
 * Host half of the Yihuan monthly-card and daily-activity bundle.
 *
 * It registers one global runtime skill with DSH's skill registry. The body is
 * read from this package's assets directory on each registration, so a profile
 * recomposition sees edits to the manual without restarting DSH. That
 * directory is also the skill's resource base for the PowerShell helpers. No
 * game process, account data, network endpoint, or file outside this package
 * is touched here. The current daily-activity routes were observed in the
 * 2026-12-24 session and extend the original monthly-card runbook.
 */
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const skillBodyUrl = new URL('./assets/SKILL.md', import.meta.url)
const assetsDir = fileURLToPath(new URL('./assets', import.meta.url))

export const name = 'yihuan-monthly-card'
export const inject = ['skills']

const skill = Object.freeze({
  name: 'yihuan-monthly-card',
  description: '《异环》月卡与日活助手的 Windows 实操手册：领取异晶开采凭证每日奖励，在探索指南无战斗冲到100活跃度，完成一咖舍收益、猎人商店消费、赠送礼物与低级材料强化弧盘并领取日活/环期任务奖励；含退出游戏和关闭启动器、UAC提权队列及窗口输入排查。',
  whenToUse: '当用户要求领取《异环》月卡/异晶开采凭证奖励、做日活或口语所说的「环石任务」、完成探索指南活跃度与相关每日任务，或排查/关闭异环游戏与启动器时加载。遵循用户划定的不做战斗、不额外消耗资源或只做到100分等范围；用户说当天月卡已领时不重复领奖，中途叫停时立即停止输入并清理。',
  source: 'custom',
  provider: 'yihuan-monthly-card',
  resourceBase: { kind: 'directory', path: assetsDir },
  metadata: Object.freeze({ version: '1.1.0', platform: 'win32' }),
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
