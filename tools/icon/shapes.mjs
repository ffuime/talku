import { curve } from './glass.mjs'

const ease = (a, b, t) => { t = Math.min(1, Math.max(0, (t - a) / (b - a))); return t * t * (3 - 2 * t) }
const stem = 52

/// Talkuの「T」。細く書き始めた横棒が右で輪を描き、そのまま縦棒になって墨だまりで終わる。
/// 縦棒は右へだけ太る。太った分だけ線の中心を右へずらし、左の縁はまっすぐに保つ
export function letter(count = 1600) {
  const line = curve('M150 400 C286 360 420 394 560 396 C744 398 880 362 880 268 C880 188 790 166 700 190 C572 224 508 338 508 510 C508 620 508 690 508 780',
    (t) => 15 + (stem - 15) * ease(0, 0.5, t) + 60 * ease(0.66, 1, t) ** 1.1, count)
  for (const p of line) p.x += Math.max(0, p.r - stem)
  return line
}
