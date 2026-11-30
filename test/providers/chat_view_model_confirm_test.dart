import 'package:flutter_app/ui/chat/models/ai_action_model.dart';
import 'package:flutter_app/ui/chat/providers/chat_view_model.dart';
import 'package:flutter_app/ui/chat/services/ai_action_gateway.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeGateway implements AiActionGateway {
  AiConfirmResponse confirmResult = const AiConfirmResponse();
  AiConfirmResponse otpResult = const AiConfirmResponse();
  Object? confirmError;
  Object? otpError;
  Object? cancelError;
  Object? resendError;
  Object? recoverError;
  AiPendingConfirm? recoverResult;

  final List<String> confirmTokens = [];
  final List<String> otpCodes = [];
  final List<String> cancelTokens = [];
  final List<String?> cancelRequestIds = [];
  final List<String> recoverConversations = [];
  int resendCount = 0;

  @override
  Future<AiConfirmResponse> confirm(String token) async {
    confirmTokens.add(token);
    if (confirmError != null) throw confirmError!;
    return confirmResult;
  }

  @override
  Future<AiConfirmResponse> confirmWithOtp(String code) async {
    otpCodes.add(code);
    if (otpError != null) throw otpError!;
    return otpResult;
  }

  @override
  Future<void> cancel(String token, {String? requestId}) async {
    cancelTokens.add(token);
    cancelRequestIds.add(requestId);
    if (cancelError != null) throw cancelError!;
  }

  @override
  Future<AiConfirmResponse> resendOtp() async {
    resendCount += 1;
    if (resendError != null) throw resendError!;
    return AiConfirmResponse(
      success: true,
      otpExpiresAt: DateTime.now().millisecondsSinceEpoch + 300000,
    );
  }

  @override
  Future<AiPendingConfirm?> recoverPending(String conversationId) async {
    recoverConversations.add(conversationId);
    if (recoverError != null) throw recoverError!;
    return recoverResult;
  }
}

AiConfirmData _confirmData({
  String action = 'withdraw',
  String token = 'tok-1',
  String? requestId,
}) {
  return AiConfirmData(
    action: action,
    title: '提现确认',
    fields: const [AiConfirmField(label: '金额', value: '₱500')],
    confirmToken: token,
    expiresAt: DateTime.now().millisecondsSinceEpoch + 60000,
    requestId: requestId,
    needsOtp: true,
  );
}

void main() {
  ChatViewModel buildViewModel(_FakeGateway gateway) {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final provider = Provider<ChatViewModel>(
      (ref) => ChatViewModel(
        'conv-1',
        ref,
        gateway: gateway,
        autoInit: false,
      ),
    );
    return container.read(provider);
  }

  group('ChatListState.copyWith clearConfirm', () {
    test('clearConfirm sets confirmData to null', () {
      final state = ChatListState(confirmData: _confirmData());
      final cleared = state.copyWith(clearConfirm: true);
      expect(cleared.confirmData, isNull);
    });

    test('default copyWith keeps existing confirmData', () {
      final data = _confirmData();
      final state = ChatListState(confirmData: data);
      final copied = state.copyWith(confirmCardStatus: ConfirmCardStatus.success);
      expect(copied.confirmData, same(data));
    });
  });

  group('ChatViewModel token confirm', () {
    test('successful token confirm closes the card without calling business APIs', () async {
      final gateway = _FakeGateway()
        ..confirmResult = const AiConfirmResponse(success: true);
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());

      await vm.confirmAction();

      expect(gateway.confirmTokens, ['tok-1']);
      expect(vm.state.confirmData, isNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.success);
    });

    test('needOtp switches the card into awaitingOtp', () async {
      final gateway = _FakeGateway()
        ..confirmResult = const AiConfirmResponse(needOtp: true);
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());

      await vm.confirmAction();

      expect(vm.state.confirmData, isNotNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.awaitingOtp);
    });

    test('expired card cannot confirm and does not hit the gateway', () async {
      final gateway = _FakeGateway();
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());
      vm.markConfirmExpired();

      await vm.confirmAction();

      expect(vm.state.confirmCardStatus, ConfirmCardStatus.expired);
      expect(gateway.confirmTokens, isEmpty);
    });

    test('confirm failure keeps the card and shows the message', () async {
      final gateway = _FakeGateway()
        ..confirmError = const AiActionException('服务繁忙');
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());

      await vm.confirmAction();

      expect(vm.state.confirmData, isNotNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.failed);
      expect(vm.state.confirmErrorMessage, '服务繁忙');
    });

    test('token invalid/expired is terminal: card goes expired and cannot retry',
        () async {
      final gateway = _FakeGateway()
        ..confirmError =
            const AiActionException('Confirm token invalid or expired');
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());

      await vm.confirmAction();

      expect(vm.state.confirmData, isNotNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.expired);

      // 再点一次不应再打网关（按钮已禁用）。
      await vm.confirmAction();
      expect(gateway.confirmTokens, ['tok-1']);
    });

    test('success=false with terminal token message also goes expired', () async {
      final gateway = _FakeGateway()
        ..confirmResult = const AiConfirmResponse(
          success: false,
          message: 'Confirm token invalid or expired',
        );
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());

      await vm.confirmAction();

      expect(vm.state.confirmCardStatus, ConfirmCardStatus.expired);
    });
  });

  group('ChatViewModel OTP confirm', () {
    Future<ChatViewModel> awaitingOtp(_FakeGateway gateway) async {
      final vm = buildViewModel(gateway);
      gateway.confirmResult = const AiConfirmResponse(needOtp: true);
      vm.setConfirm(_confirmData());
      await vm.confirmAction();
      return vm;
    }

    test('correct OTP closes the card', () async {
      final gateway = _FakeGateway();
      final vm = await awaitingOtp(gateway);
      gateway.otpResult = const AiConfirmResponse(success: true);

      await vm.submitConfirmOtp('123456');

      expect(gateway.otpCodes, ['123456']);
      expect(vm.state.confirmData, isNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.success);
    });

    test('wrong OTP keeps input state and surfaces an error', () async {
      final gateway = _FakeGateway();
      final vm = await awaitingOtp(gateway);
      gateway.otpError = const AiActionException('验证码错误');

      await vm.submitConfirmOtp('000000');

      expect(vm.state.confirmData, isNotNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.awaitingOtp);
      expect(vm.state.confirmErrorMessage, '验证码错误');
    });

    test('business failure response keeps awaitingOtp with message', () async {
      final gateway = _FakeGateway();
      final vm = await awaitingOtp(gateway);
      gateway.otpResult = const AiConfirmResponse(
        success: false,
        message: '验证码已过期',
      );

      await vm.submitConfirmOtp('111111');

      expect(vm.state.confirmCardStatus, ConfirmCardStatus.awaitingOtp);
      expect(vm.state.confirmErrorMessage, '验证码已过期');
    });
  });

  group('ChatViewModel OTP lifecycle', () {
    test('needOtp stores the server expiry timestamp', () async {
      final gateway = _FakeGateway()
        ..confirmResult = AiConfirmResponse(
          needOtp: true,
          otpExpiresAt: 123456789,
        );
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());

      await vm.confirmAction();

      expect(vm.state.confirmCardStatus, ConfirmCardStatus.awaitingOtp);
      expect(vm.state.confirmOtpExpiresAt, 123456789);
    });

    test('resend refreshes the expiry and clears stale errors', () async {
      final gateway = _FakeGateway()
        ..confirmResult = const AiConfirmResponse(needOtp: true);
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());
      await vm.confirmAction();

      await vm.resendConfirmOtp();

      expect(gateway.resendCount, 1);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.awaitingOtp);
      expect(vm.state.confirmOtpExpiresAt, greaterThan(0));
      expect(vm.state.confirmErrorMessage, isNull);
    });

    test('double OTP submit only hits the gateway once', () async {
      final gateway = _FakeGateway()
        ..confirmResult = const AiConfirmResponse(needOtp: true);
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());
      await vm.confirmAction();

      final first = vm.submitConfirmOtp('123456');
      final second = vm.submitConfirmOtp('123456');
      await Future.wait([first, second]);

      expect(gateway.otpCodes, ['123456']);
    });
  });

  group('ChatViewModel cancel', () {
    test('cancel calls the cancel endpoint and closes locally', () async {
      final gateway = _FakeGateway();
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());

      await vm.cancelConfirm();

      expect(gateway.cancelTokens, ['tok-1']);
      expect(vm.state.confirmData, isNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.cancelled);
    });

    test('cancel network failure still closes locally', () async {
      final gateway = _FakeGateway()..cancelError = Exception('offline');
      final vm = buildViewModel(gateway);
      vm.setConfirm(_confirmData());

      await vm.cancelConfirm();

      expect(vm.state.confirmData, isNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.cancelled);
    });
  });

  group('ChatViewModel action result', () {
    test('success result closes the card', () {
      final vm = buildViewModel(_FakeGateway());
      vm.setConfirm(_confirmData());

      vm.handleActionResult(
        AiActionResult(action: 'withdraw', success: true, message: '已提交'),
      );

      expect(vm.state.confirmData, isNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.success);
    });

    test('failure result keeps the card and shows the reason', () {
      final vm = buildViewModel(_FakeGateway());
      vm.setConfirm(_confirmData());

      vm.handleActionResult(
        AiActionResult(action: 'withdraw', success: false, message: '余额不足'),
      );

      expect(vm.state.confirmData, isNotNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.failed);
      expect(vm.state.confirmErrorMessage, '余额不足');
    });

    test('unrelated action result is ignored', () {
      final vm = buildViewModel(_FakeGateway());
      vm.setConfirm(_confirmData(action: 'withdraw'));

      vm.handleActionResult(
        AiActionResult(action: 'draw', success: true, message: 'done'),
      );

      expect(vm.state.confirmData, isNotNull);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.pending);
    });
  });

  group('ChatViewModel recovered pending', () {
    AiPendingConfirm pendingCreated({
      String requestId = 'req-1',
      String token = 'tok-new',
      String action = 'claim_coupon',
    }) {
      return AiPendingConfirm(
        status: 'CONFIRM_CREATED',
        card: AiConfirmData(
          action: action,
          title: '领券确认',
          fields: const [AiConfirmField(label: '优惠券', value: 'Big Spender')],
          confirmToken: token,
          expiresAt: DateTime.now().millisecondsSinceEpoch + 60000,
          requestId: requestId,
        ),
      );
    }

    AiPendingConfirm pendingOtp({String requestId = 'req-1'}) {
      return AiPendingConfirm(
        status: 'CONFIRMED',
        card: AiConfirmData(
          action: 'withdraw',
          title: '提现确认',
          fields: const [AiConfirmField(label: '金额', value: '₱500')],
          confirmToken: '',
          requestId: requestId,
          needsOtp: true,
        ),
        otpExpiresAt: 1730000200000,
      );
    }

    test('applies a CONFIRM_CREATED card when none is showing', () {
      final vm = buildViewModel(_FakeGateway());

      vm.applyRecoveredPending(pendingCreated());

      expect(vm.state.confirmData, isNotNull);
      expect(vm.state.confirmData!.confirmToken, 'tok-new');
      expect(vm.state.confirmData!.requestId, 'req-1');
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.pending);
    });

    test('keeps a live card for the same requestId (no overwrite)', () {
      final vm = buildViewModel(_FakeGateway());
      final live = _confirmData(requestId: 'req-1');
      vm.setConfirm(live);

      vm.applyRecoveredPending(pendingCreated(requestId: 'req-1'));

      expect(vm.state.confirmData, same(live));
      expect(vm.state.confirmData!.confirmToken, 'tok-1');
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.pending);
    });

    test('replaces an expired card with the recovered one', () {
      final vm = buildViewModel(_FakeGateway());
      vm.setConfirm(_confirmData(requestId: 'req-1'));
      vm.markConfirmExpired();

      vm.applyRecoveredPending(pendingCreated(requestId: 'req-1'));

      expect(vm.state.confirmCardStatus, ConfirmCardStatus.pending);
      expect(vm.state.confirmData!.confirmToken, 'tok-new');
    });

    test('replaces a failed card with the recovered one', () {
      final vm = buildViewModel(_FakeGateway());
      vm.setConfirm(_confirmData(requestId: 'req-1'));
      vm.handleActionResult(
        AiActionResult(action: 'withdraw', success: false, message: '服务繁忙'),
      );

      vm.applyRecoveredPending(pendingCreated(requestId: 'req-1'));

      expect(vm.state.confirmCardStatus, ConfirmCardStatus.pending);
      expect(vm.state.confirmData!.confirmToken, 'tok-new');
      expect(vm.state.confirmErrorMessage, isNull);
    });

    test('CONFIRMED recovery goes straight into awaitingOtp with expiry', () {
      final vm = buildViewModel(_FakeGateway());

      vm.applyRecoveredPending(pendingOtp());

      expect(vm.state.confirmCardStatus, ConfirmCardStatus.awaitingOtp);
      expect(vm.state.confirmData!.confirmToken, '');
      expect(vm.state.confirmData!.requestId, 'req-1');
      expect(vm.state.confirmOtpExpiresAt, 1730000200000);
    });

    test('a pending OTP flow is not displaced by a different clickable card',
        () {
      final vm = buildViewModel(_FakeGateway());
      vm.applyRecoveredPending(pendingOtp(requestId: 'req-otp'));

      vm.applyRecoveredPending(pendingCreated(requestId: 'req-new'));

      expect(vm.state.confirmCardStatus, ConfirmCardStatus.awaitingOtp);
      expect(vm.state.confirmData!.requestId, 'req-otp');
    });

    test('cancelling a recovered OTP card submits its requestId', () async {
      final gateway = _FakeGateway();
      final vm = buildViewModel(gateway);
      vm.applyRecoveredPending(pendingOtp(requestId: 'req-otp'));

      await vm.cancelConfirm();

      // 恢复出的待输码卡没有令牌，只能靠 requestId 绑定待执行任务。
      expect(gateway.cancelTokens, ['']);
      expect(gateway.cancelRequestIds, ['req-otp']);
      expect(vm.state.confirmCardStatus, ConfirmCardStatus.cancelled);
    });
  });
}
