# AI 确认卡片主题对齐 — 设计

**日期**: 2026-11-23
**范围**: 仅 [`lib/ui/chat/components/bubbles/ai_confirm_card.dart`](../../../lib/ui/chat/components/bubbles/ai_confirm_card.dart)
**状态**: 待批准

## 意图与原因

确认卡片目前使用 Material 3 的 `Theme.of(context).colorScheme` 取色，而 App 内其他卡片统一使用设计 token（`bgMobilePrimary` + `borderPrimary` + 12 圆角）。结果是在默认深色主题下，卡片表面、描边和文字与 App 其他卡片不一致，用户反馈"跟主题不配"。

## 目标

- 卡片改用设计 token 取色，与 App 现有卡片语言一致（同时自动适配明暗主题）。
- 只改颜色/描边/按钮配色等主题相关属性。

## 非目标

- 不改布局、间距、字号、圆角数值、组件结构。
- 不替换 `ElevatedButton` / `OutlinedButton` 为共享 `Button` 组件。
- 不改头像尺寸、卡片宽度、动画、阴影逻辑。
- 不改状态机、计时器、回调、文案。
- 不修改其他任何文件。

## 反目标

- 出现任何行为变化（点击、倒计时、OTP、过期）即为失败。
- 为避免"看起来更好"而顺手调整间距或层级。

## 约束

- 仅编辑 `ai_confirm_card.dart`；token 均来自 `lib/theme/design_tokens.g.dart` 的 `context.*` 扩展。
- 完成后 `dart analyze lib/` 无新增告警。

## 方案

已排除：白色气泡风（与 App 卡片语言不符）、整卡品牌色底（过重）。

采用：**token 等价替换**。保留现有结构与尺寸，只把 `colorScheme` 取色替换为等价设计 token。

## 取色映射

| 用途 | 现在 | 改为 |
|---|---|---|
| 卡片背景 | `cs.surfaceContainerHigh` | `context.bgMobilePrimary` |
| 卡片描边 | `cs.outlineVariant.withOpacity(0.4)` | `context.borderPrimary` |
| 头像底 | `cs.surfaceContainerHighest` | `context.bgSecondary` |
| 头像图标 | `cs.onSurfaceVariant` | `context.textTertiary600` |
| 标题 | `cs.onSurface` | `context.textPrimary900` |
| 字段名 | `cs.onSurfaceVariant` | `context.textTertiary600` |
| 字段值 | `cs.onSurface` | `context.textPrimary900` |
| 普通状态/提示文字 | `cs.onSurfaceVariant` | `context.textTertiary600` |
| 过期/超时状态文字 | `cs.tertiary` | `context.textWarningPrimary600` |
| 失败/错误文字 | `cs.error` | `context.textErrorPrimary600` |
| 主按钮底色 | `cs.primary` | `context.bgBrandSolid` |
| 主按钮前景/加载指示 | `cs.onPrimary` | `context.textPrimaryOnBrand` |
| 次按钮前景 | 主题默认 | `context.textPrimary900` |
| 次按钮描边 | 主题默认 | `context.borderPrimary` |
| OTP 输入框文字 | `cs.onSurface` | `context.textPrimary900` |
| OTP 输入框提示 | `cs.onSurfaceVariant` | `context.textPlaceholder` |
| 阴影 | 现有浅色阴影（深色禁用） | 保持不变 |

## 验证

- 明暗两种主题下目视确认卡片与 App 其他卡片一致。
- 确认/取消/OTP/过期/失败各状态颜色正确。
- `dart analyze lib/` 无新增告警。

## 留给实施者

- 具体替换位置以文件中实际 `colorScheme` 引用为准，映射表未覆盖的引用需保持语义等价。
- 若某个 token 在明暗主题下对比度不足，报告后再决定，不自行引入新颜色。
