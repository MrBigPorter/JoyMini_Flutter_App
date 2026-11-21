import 'package:flutter/material.dart';
import 'package:flutter_app/ui/chat/components/bubbles/ai_confirm_card.dart';
import 'package:flutter_app/ui/chat/models/ai_action_model.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget wrap(Widget child) {
    return ScreenUtilInit(
      designSize: const Size(375, 812),
      builder: (_, _) => MaterialApp(home: Scaffold(body: child)),
    );
  }

  AiConfirmData data({
    String action = 'withdraw',
    String? title = '提现确认',
    List<AiConfirmField> fields = const [
      AiConfirmField(label: '金额', value: '₱500'),
    ],
    int expiresAt = 0,
  }) {
    return AiConfirmData(
      action: action,
      title: title,
      fields: fields,
      confirmToken: 'tok-1',
      expiresAt: expiresAt,
      needsOtp: true,
    );
  }

  AiConfirmCard card(
    AiConfirmData data, {
    Key? key,
    ConfirmCardStatus status = ConfirmCardStatus.pending,
    String? errorMessage,
    VoidCallback? onConfirm,
    VoidCallback? onCancel,
    ValueChanged<String>? onSubmitOtp,
    VoidCallback? onExpired,
  }) {
    return AiConfirmCard(
      key: key,
      data: data,
      status: status,
      errorMessage: errorMessage,
      onConfirm: onConfirm ?? () {},
      onCancel: onCancel ?? () {},
      onSubmitOtp: onSubmitOtp,
      onExpired: onExpired,
    );
  }

  group('AiConfirmCard generic rendering', () {
    testWidgets('renders server title and fields for an unknown action',
        (tester) async {
      await tester.pumpWidget(
        wrap(
          card(
            data(
              action: 'mystery_action',
              title: '神秘操作',
              fields: const [
                AiConfirmField(label: '参数A', value: '值A'),
                AiConfirmField(label: '参数B', value: '值B'),
              ],
            ),
          ),
        ),
      );

      expect(find.text('神秘操作'), findsOneWidget);
      expect(find.text('参数A'), findsOneWidget);
      expect(find.text('值A'), findsOneWidget);
      expect(find.text('参数B'), findsOneWidget);
      expect(find.text('值B'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('falls back to legacy summary when fields are absent',
        (tester) async {
      final legacy = AiConfirmData(
        action: 'withdraw',
        summary: const {'amount': '₱120', 'channel': 'GCash'},
        confirmToken: 'tok-legacy',
        expiresAt: 0,
      );
      await tester.pumpWidget(wrap(card(legacy)));

      expect(find.text('提现确认'), findsOneWidget);
      expect(find.text('₱120'), findsOneWidget);
      expect(find.text('GCash'), findsOneWidget);
    });
  });

  group('AiConfirmCard expiry', () {
    testWidgets('expires when expiresAt elapses and disables buttons',
        (tester) async {
      var expiredNotified = false;
      final expiring = data(
        expiresAt: DateTime.now().millisecondsSinceEpoch + 50,
      );

      await tester.pumpWidget(
        wrap(
          card(
            expiring,
            onExpired: () => expiredNotified = true,
          ),
        ),
      );

      expect(find.text('已过期，请让 AI 重新发起'), findsNothing);

      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('已过期，请让 AI 重新发起'), findsOneWidget);
      expect(expiredNotified, isTrue);

      final confirmButton = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, '确认'),
      );
      final cancelButton = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, '取消'),
      );
      expect(confirmButton.onPressed, isNull);
      expect(cancelButton.onPressed, isNull);
    });

    testWidgets('does not expire after entering the OTP stage',
        (tester) async {
      var expiredNotified = false;
      const cardKey = Key('otp-expiry-card');
      final expiring = data(
        expiresAt: DateTime.now().millisecondsSinceEpoch + 50,
      );

      await tester.pumpWidget(
        wrap(
          card(
            expiring,
            key: cardKey,
            onExpired: () => expiredNotified = true,
          ),
        ),
      );

      // 用户在卡片有效期内点了确认，进入验证码阶段。
      await tester.pumpWidget(
        wrap(
          card(
            expiring,
            key: cardKey,
            status: ConfirmCardStatus.awaitingOtp,
            onExpired: () => expiredNotified = true,
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('已过期，请让 AI 重新发起'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(expiredNotified, isFalse);
    });
  });

  group('AiConfirmCard OTP input', () {
    testWidgets('submits a six-digit code through the callback',
        (tester) async {
      String? submitted;
      await tester.pumpWidget(
        wrap(
          card(
            data(),
            status: ConfirmCardStatus.awaitingOtp,
            onSubmitOtp: (code) => submitted = code,
          ),
        ),
      );

      await tester.enterText(find.byType(TextField), '123456');
      await tester.pump();
      await tester.tap(find.widgetWithText(ElevatedButton, '提交'));
      await tester.pump();

      expect(submitted, '123456');
    });

    testWidgets('keeps the entered code when an error is shown',
        (tester) async {
      const cardKey = Key('otp-card');
      final model = data();

      await tester.pumpWidget(
        wrap(
          card(
            model,
            key: cardKey,
            status: ConfirmCardStatus.awaitingOtp,
          ),
        ),
      );

      await tester.enterText(find.byType(TextField), '654321');
      await tester.pump();

      // Simulate a failed submission rebuild with the same widget identity.
      await tester.pumpWidget(
        wrap(
          card(
            model,
            key: cardKey,
            status: ConfirmCardStatus.awaitingOtp,
            errorMessage: '验证码错误',
          ),
        ),
      );

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller?.text, '654321');
      expect(find.text('验证码错误'), findsOneWidget);
    });

    testWidgets('does not submit until six digits are entered',
        (tester) async {
      var submitCount = 0;
      await tester.pumpWidget(
        wrap(
          card(
            data(),
            status: ConfirmCardStatus.awaitingOtp,
            onSubmitOtp: (_) => submitCount++,
          ),
        ),
      );

      await tester.enterText(find.byType(TextField), '123');
      await tester.pump();
      await tester.tap(find.widgetWithText(ElevatedButton, '提交'));
      await tester.pump();

      expect(submitCount, 0);
    });
  });
}
