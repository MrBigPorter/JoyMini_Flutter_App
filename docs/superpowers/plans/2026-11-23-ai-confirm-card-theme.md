# AI 确认卡片主题对齐 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 AI 确认卡片的取色从 Material 3 `colorScheme` 换成 App 设计 token，使其与 App 其他卡片一致，并自动适配明暗主题。

**Architecture:** 只在 `ai_confirm_card.dart` 内做颜色、描边、按钮配色的等价替换；布局、尺寸、组件树、状态机、计时器、文案全部保持不变。用现有 widget 测试固定 token 颜色（红 → 绿）。

**Tech Stack:** Flutter, Dart, flutter_test, `lib/theme/design_tokens.g.dart` 的 `context.*` 扩展。

**Spec:** `docs/superpowers/specs/2026-11-23-ai-confirm-card-theme-design.md`

## Global Constraints

- 产品代码只允许修改 `lib/ui/chat/components/bubbles/ai_confirm_card.dart`。
- 测试代码只允许修改 `test/widgets/ai_confirm_card_test.dart`。
- 不新增文件、不改其他文件、不加依赖。
- 不改布局、间距、字号、字重、圆角数值、组件结构、状态机、计时器、回调、文案。
- 不把 `ElevatedButton` / `OutlinedButton` 换成共享 `Button` 组件。
- 所有颜色取自 `lib/theme/design_tokens.g.dart` 的 `context.*` 扩展；不得硬编码色值。
- `dart analyze lib/` 不得出现新增告警。

## Review Focus

- 默认深色主题下卡片表面与描边是否可见、不糊成一片 —— 用 dark token 断言。
- 标题、字段名、字段值三级文字颜色是否可区分 —— 用 text token 断言。
- 主按钮（品牌橙）与次按钮（描边）配色是否与 App 其他卡片一致 —— 用按钮样式断言。
- 过期（warning）与失败（error）状态色是否落到正确语义 —— 用状态断言。
- OTP 阶段的输入文字与提示色是否可读 —— 用 TextField 断言。

---

### Task 1: 用 token 替换确认卡片取色

**Files:**
- Modify: `lib/ui/chat/components/bubbles/ai_confirm_card.dart`
- Test: `test/widgets/ai_confirm_card_test.dart`

**Interfaces:**
- Consumes: `lib/theme/design_tokens.g.dart` 的 `context.bgMobilePrimary`、`context.borderPrimary`、`context.bgSecondary`、`context.textPrimary900`、`context.textTertiary600`、`context.textWarningPrimary600`、`context.textErrorPrimary600`、`context.textPlaceholder`、`context.bgBrandSolid`、`context.textPrimaryOnBrand`。
- Produces: 无新增公开接口；卡片对外 props 与回调保持不变。

- [ ] **Step 1: 给测试包装器加上主题亮度参数，并新增 token 断言**

修改 `test/widgets/ai_confirm_card_test.dart`：

在文件顶部加入：

```dart
import 'package:flutter_app/theme/design_tokens.g.dart';
```

把现有的 `wrap` 改成：

```dart
  Widget wrap(Widget child, {Brightness brightness = Brightness.light}) {
    return ScreenUtilInit(
      designSize: const Size(375, 812),
      builder: (_, _) => MaterialApp(
        theme: brightness == Brightness.dark
            ? ThemeData.dark()
            : ThemeData.light(),
        home: Scaffold(body: child),
      ),
    );
  }
```

在 `void main() {` 内、现有 group 之前，加入辅助函数与新的 group：

```dart
  BoxDecoration cardDecoration(WidgetTester tester) {
    final decorated = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) {
          final d = c.decoration;
          return d is BoxDecoration && d.border != null;
        })
        .toList();
    expect(decorated, hasLength(1));
    return decorated.single.decoration! as BoxDecoration;
  }

  group('AiConfirmCard theme tokens', () {
    testWidgets('uses app surface and border tokens in light theme',
        (tester) async {
      await tester.pumpWidget(wrap(card(data())));

      final deco = cardDecoration(tester);
      expect(deco.color, TokensLight.bgMobilePrimary);
      expect((deco.border! as Border).top.color, TokensLight.borderPrimary);
    });

    testWidgets('uses dark tokens when the theme is dark', (tester) async {
      await tester.pumpWidget(
        wrap(card(data()), brightness: Brightness.dark),
      );

      final deco = cardDecoration(tester);
      expect(deco.color, TokensDark.bgMobilePrimary);
      expect((deco.border! as Border).top.color, TokensDark.borderPrimary);
    });

    testWidgets('uses text tokens for title, label and value',
        (tester) async {
      await tester.pumpWidget(wrap(card(data())));

      expect(
        tester.widget<Text>(find.text('提现确认')).style?.color,
        TokensLight.textPrimary900,
      );
      expect(
        tester.widget<Text>(find.text('金额')).style?.color,
        TokensLight.textTertiary600,
      );
      expect(
        tester.widget<Text>(find.text('₱500')).style?.color,
        TokensLight.textPrimary900,
      );
    });

    testWidgets('uses brand tokens for confirm and outline cancel buttons',
        (tester) async {
      await tester.pumpWidget(wrap(card(data())));

      final confirm = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, '确认'),
      );
      expect(
        confirm.style?.backgroundColor?.resolve(<MaterialState>{}),
        TokensLight.bgBrandSolid,
      );
      expect(
        confirm.style?.foregroundColor?.resolve(<MaterialState>{}),
        TokensLight.textPrimaryOnBrand,
      );

      final cancel = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, '取消'),
      );
      expect(
        cancel.style?.foregroundColor?.resolve(<MaterialState>{}),
        TokensLight.textPrimary900,
      );
      expect(
        cancel.style?.side?.resolve(<MaterialState>{})?.color,
        TokensLight.borderPrimary,
      );
    });

    testWidgets('uses warning and error tokens for expired and failed states',
        (tester) async {
      await tester.pumpWidget(
        wrap(card(data(), status: ConfirmCardStatus.expired)),
      );
      expect(
        tester
            .widget<Text>(find.text('已过期，请让 AI 重新发起'))
            .style
            ?.color,
        TokensLight.textWarningPrimary600,
      );

      await tester.pumpWidget(
        wrap(
          card(
            data(),
            status: ConfirmCardStatus.failed,
            errorMessage: '操作失败',
          ),
        ),
      );
      expect(
        tester.widget<Text>(find.text('操作失败')).style?.color,
        TokensLight.textErrorPrimary600,
      );
    });

    testWidgets('uses placeholder and primary tokens for the OTP field',
        (tester) async {
      await tester.pumpWidget(
        wrap(card(data(), status: ConfirmCardStatus.awaitingOtp)),
      );

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(
        field.decoration?.hintStyle?.color,
        TokensLight.textPlaceholder,
      );
      expect(field.style?.color, TokensLight.textPrimary900);
    });
  });
```

- [ ] **Step 2: 运行新测试，确认它们失败**

Run: `flutter test test/widgets/ai_confirm_card_test.dart --plain-name "AiConfirmCard theme tokens"`

Expected: FAIL。断言颜色得到的是当前 `colorScheme` 的颜色，不是 `TokensLight` / `TokensDark` 的值；且 `OutlinedButton.style` 可能为 `null`。

- [ ] **Step 3: 按映射表替换 `ai_confirm_card.dart` 中的取色**

删除 `build()` 中的 `final cs = Theme.of(context).colorScheme;`，保留 `isDark`，然后按下表把每一处 `cs.*` 替换为 `context.*`（所有方法内都可直接用 `State.context`）：

| 用途 | 现在 | 改为 |
|---|---|---|
| 卡片背景 | `cs.surfaceContainerHigh` | `context.bgMobilePrimary` |
| 卡片描边 | `cs.outlineVariant.withOpacity(0.4)` | `context.borderPrimary` |
| 头像底 | `cs.surfaceContainerHighest` | `context.bgSecondary` |
| 头像图标 / 标题图标 | `cs.onSurfaceVariant` | `context.textTertiary600` |
| 标题 | `cs.onSurface` | `context.textPrimary900` |
| 字段名 | `cs.onSurfaceVariant` | `context.textTertiary600` |
| 字段值 | `cs.onSurface` | `context.textPrimary900` |
| 普通提示/加载/OTP 标签文字 | `cs.onSurfaceVariant` | `context.textTertiary600` |
| 过期/超时状态文字 | `cs.tertiary` | `context.textWarningPrimary600` |
| 失败/错误文字 | `cs.error` | `context.textErrorPrimary600` |
| 主按钮底色 | `cs.primary` | `context.bgBrandSolid` |
| 主按钮前景 / 加载指示 | `cs.onPrimary` | `context.textPrimaryOnBrand` |
| OTP 输入文字 | `cs.onSurface` | `context.textPrimary900` |
| OTP 输入提示 | `cs.onSurfaceVariant` | `context.textPlaceholder` |

`OutlinedButton`（取消）当前没有显式样式，需补上与 App 一致的主题样式，其余属性不变：

```dart
              style: OutlinedButton.styleFrom(
                foregroundColor: context.textPrimary900,
                side: BorderSide(color: context.borderPrimary),
              ),
```

保持不变的属性：所有 `EdgeInsets`、`SizedBox` 尺寸、`fontSize`、`fontWeight`、`BorderRadius`、阴影逻辑（`isDark` 分支）、`onPressed` 判断、计时器、状态机、文案、组件类型。

- [ ] **Step 4: 运行测试，确认全部通过**

Run: `flutter test test/widgets/ai_confirm_card_test.dart`

Expected: PASS（原有用例 + 新增 "AiConfirmCard theme tokens" 用例全部通过）。

- [ ] **Step 5: 静态检查**

Run: `dart analyze lib/`

Expected: `No issues found!`

- [ ] **Step 6: 明暗主题目视核对**

启动 App，进入带确认卡片的 AI 会话，分别在浅色与深色主题下核对：

- 卡片背景/描边与 App 其他卡片一致，深色下不糊
- 主按钮为品牌橙、次按钮为描边
- 过期态为 warning 色、失败态为 error 色
- OTP 输入框文字与提示可读

Expected: 无遮挡、无对比度不足；如有问题，报告后再调整，不自行新增硬编码颜色。

- [ ] **Step 7: 提交**

```bash
git add lib/ui/chat/components/bubbles/ai_confirm_card.dart test/widgets/ai_confirm_card_test.dart
git commit -m "fix(chat): align AI confirm card colors with app tokens"
```
