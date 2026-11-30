import 'package:flutter_app/ui/chat/models/ai_action_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AiConfirmData parsing', () {
    test('parses server-rendered title, fields, needsOtp and requestId', () {
      final data = AiConfirmData.fromJson(const {
        'conversationId': 'c-1',
        'action': 'withdraw',
        'title': '提现确认',
        'fields': [
          {'label': '金额', 'value': '₱500'},
          {'label': '渠道', 'value': 'GCash'},
        ],
        'summary': {'amount': '500', 'channel': 'old'},
        'confirmToken': 'tok',
        'expiresAt': 1730000000000,
        'requestId': 'req-1',
        'needsOtp': true,
      });

      expect(data.conversationId, 'c-1');
      expect(data.action, 'withdraw');
      expect(data.displayTitle, '提现确认');
      expect(data.displayFields.map((f) => f.label), ['金额', '渠道']);
      expect(data.displayFields.map((f) => f.value), ['₱500', 'GCash']);
      expect(data.confirmToken, 'tok');
      expect(data.expiresAt, 1730000000000);
      expect(data.requestId, 'req-1');
      expect(data.needsOtp, isTrue);
    });

    test('falls back to summary for legacy payload without title/fields', () {
      final data = AiConfirmData.fromJson(const {
        'action': 'withdraw',
        'summary': {'amount': '₱100', 'channel': 'Maya'},
        'confirmToken': 'tok',
        'expiresAt': 123,
      });

      expect(data.displayTitle, '提现确认');
      expect(data.displayFields.map((f) => f.label), ['金额', '渠道']);
      expect(data.displayFields.map((f) => f.value), ['₱100', 'Maya']);
      expect(data.needsOtp, isFalse);
      expect(data.requestId, isNull);
    });

    test('unknown action with fields renders generically without crashing', () {
      final data = AiConfirmData.fromJson(const {
        'action': 'mystery_action',
        'title': '神秘操作',
        'fields': [
          {'label': '参数A', 'value': '值A'},
        ],
        'confirmToken': 'tok',
        'expiresAt': 0,
      });

      expect(data.displayTitle, '神秘操作');
      expect(data.displayFields.single.label, '参数A');
    });

    test('unknown action without fields falls back to empty fields', () {
      final data = AiConfirmData.fromJson(const {
        'action': 'mystery_action',
        'summary': {'foo': 'bar'},
        'confirmToken': 'tok',
        'expiresAt': 0,
      });

      expect(data.displayTitle, '操作确认');
      expect(data.displayFields, isEmpty);
    });

    test('tolerates missing optional values', () {
      final data = AiConfirmData.fromJson(const {});
      expect(data.action, '');
      expect(data.confirmToken, '');
      expect(data.expiresAt, 0);
      expect(data.displayFields, isEmpty);
    });
  });

  group('AiActionResult parsing', () {
    test('parses success payload', () {
      final result = AiActionResult.fromJson(const {
        'action': 'withdraw',
        'success': true,
        'message': '提现申请已提交',
      });
      expect(result.action, 'withdraw');
      expect(result.success, isTrue);
      expect(result.message, '提现申请已提交');
    });

    test('parses failure payload and defaults missing message', () {
      final result = AiActionResult.fromJson(const {'success': false});
      expect(result.action, '');
      expect(result.success, isFalse);
      expect(result.message, '');
    });
  });

  group('AiConfirmResponse parsing', () {
    test('needOtp response', () {
      final response = AiConfirmResponse.fromJson(const {'needOtp': true});
      expect(response.needOtp, isTrue);
      expect(response.success, isFalse);
    });

    test('success response', () {
      final response = AiConfirmResponse.fromJson(const {
        'success': true,
        'message': 'ok',
      });
      expect(response.needOtp, isFalse);
      expect(response.success, isTrue);
      expect(response.message, 'ok');
    });
  });

  group('AiPendingConfirm parsing', () {
    test('CONFIRM_CREATED：带新令牌，按普通卡片展示', () {
      final pending = AiPendingConfirm.fromJson(const {
        'status': 'CONFIRM_CREATED',
        'conversationId': 'c-1',
        'requestId': 'req-1',
        'action': 'claim_coupon',
        'title': '领券确认',
        'fields': [
          {'label': '优惠券', 'value': 'Big Spender'},
        ],
        'summary': {'couponId': 'coupon-1'},
        'needsOtp': false,
        'confirmToken': 'tok-new',
        'expiresAt': 1730000000000,
      });

      expect(pending.status, 'CONFIRM_CREATED');
      expect(pending.awaitingOtp, isFalse);
      expect(pending.card.confirmToken, 'tok-new');
      expect(pending.card.requestId, 'req-1');
      expect(pending.card.displayTitle, '领券确认');
      expect(pending.card.displayFields.single.value, 'Big Spender');
      expect(pending.card.expiresAt, 1730000000000);
      expect(pending.otpExpiresAt, 0);
    });

    test('CONFIRMED：无令牌，带验证码截止时间（epoch ms）', () {
      final pending = AiPendingConfirm.fromJson(const {
        'status': 'CONFIRMED',
        'conversationId': 'c-1',
        'requestId': 'req-2',
        'action': 'withdraw',
        'title': '提现确认',
        'summary': {'amount': '500', 'channel': 'GCash'},
        'needsOtp': true,
        'otpExpiresAt': 1730000200000,
      });

      expect(pending.status, 'CONFIRMED');
      expect(pending.awaitingOtp, isTrue);
      expect(pending.card.confirmToken, '');
      expect(pending.card.needsOtp, isTrue);
      expect(pending.otpExpiresAt, 1730000200000);
      expect(pending.card.displayFields.map((f) => f.label), ['金额', '渠道']);
    });

    test('CONFIRMED 的 ISO 时间串也能解析（服务端历史格式容错）', () {
      final pending = AiPendingConfirm.fromJson(const {
        'status': 'CONFIRMED',
        'action': 'withdraw',
        'otpExpiresAt': '2024-10-25T12:00:00.000Z',
      });

      expect(
        pending.otpExpiresAt,
        DateTime.parse('2024-10-25T12:00:00.000Z').millisecondsSinceEpoch,
      );
    });

    test('缺失 status 时按可点击卡片处理', () {
      final pending = AiPendingConfirm.fromJson(const {
        'action': 'claim_coupon',
        'confirmToken': 'tok',
      });

      expect(pending.status, 'CONFIRM_CREATED');
      expect(pending.awaitingOtp, isFalse);
      expect(pending.otpExpiresAt, 0);
    });

    test('fromResponse：pending 为空或缺失时返回 null', () {
      expect(AiPendingConfirm.fromResponse(const {'pending': null}), isNull);
      expect(AiPendingConfirm.fromResponse(const {}), isNull);
      expect(AiPendingConfirm.fromResponse(null), isNull);
      expect(AiPendingConfirm.fromResponse('bad-shape'), isNull);
    });

    test('fromResponse：有动作时解包 pending', () {
      final pending = AiPendingConfirm.fromResponse(const {
        'pending': {
          'status': 'CONFIRM_CREATED',
          'action': 'claim_coupon',
          'confirmToken': 'tok',
          'requestId': 'req-1',
        },
      });

      expect(pending, isNotNull);
      expect(pending!.card.requestId, 'req-1');
      expect(pending.card.confirmToken, 'tok');
    });
  });
}
