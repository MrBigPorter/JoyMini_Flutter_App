import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import '../../models/ai_action_model.dart';

/// 确认卡片组件 — 渲染服务端下发的 title + fields，并提供 [确认] [取消]；
/// 需要 OTP 时切换为 6 位验证码输入态。
class AiConfirmCard extends StatefulWidget {
  final AiConfirmData data;
  final ConfirmCardStatus status;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final ValueChanged<String>? onSubmitOtp;
  final VoidCallback? onExpired;
  final VoidCallback? onResendOtp;
  final VoidCallback? onOtpChanged;
  final String? errorMessage;
  /// 验证码有效期（epoch ms）；0 表示未知。
  final int otpExpiresAt;

  const AiConfirmCard({
    super.key,
    required this.data,
    required this.status,
    required this.onConfirm,
    required this.onCancel,
    this.onSubmitOtp,
    this.onExpired,
    this.onResendOtp,
    this.onOtpChanged,
    this.errorMessage,
    this.otpExpiresAt = 0,
  });

  @override
  State<AiConfirmCard> createState() => _AiConfirmCardState();
}

class _AiConfirmCardState extends State<AiConfirmCard> {
  Timer? _expiryTimer;
  Timer? _otpTimer;
  Timer? _resendTimer;
  bool _locallyExpired = false;
  int _otpRemainingMs = 0;
  int _resendCooldown = 0;
  bool _inputEdited = false;
  String? _lastError;
  final TextEditingController _otpController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _lastError = widget.errorMessage;
    _scheduleExpiry();
    _syncOtpCountdown();
  }

  @override
  void didUpdateWidget(covariant AiConfirmCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.errorMessage != widget.errorMessage &&
        widget.errorMessage != null) {
      _inputEdited = false;
    }
    if (oldWidget.otpExpiresAt != widget.otpExpiresAt) {
      _syncOtpCountdown();
    }
    if (oldWidget.data.confirmToken != widget.data.confirmToken ||
        oldWidget.data.expiresAt != widget.data.expiresAt) {
      _locallyExpired = false;
      _otpController.clear();
      _scheduleExpiry();
      return;
    }

    // 已进入验证码阶段：卡片 token 的 60s 有效期不再约束 OTP。
    // 服务端 pending 任务有自己的有效期（≥ OTP 有效期），到点由提交结果反馈。
    final wasOtp = _isOtpPhase(oldWidget.status);
    final isOtp = _isOtpPhase(widget.status);
    if (isOtp && !wasOtp) {
      _expiryTimer?.cancel();
      _expiryTimer = null;
      _locallyExpired = false;
    }
  }

  bool _isOtpPhase(ConfirmCardStatus status) =>
      status == ConfirmCardStatus.awaitingOtp ||
      status == ConfirmCardStatus.otpSubmitting;

  void _syncOtpCountdown() {
    _otpTimer?.cancel();
    _otpTimer = null;
    if (!_isOtpPhase(widget.status) || widget.otpExpiresAt <= 0) {
      _otpRemainingMs = 0;
      return;
    }
    void tick() {
      if (!mounted) return;
      final remaining = widget.otpExpiresAt - DateTime.now().millisecondsSinceEpoch;
      setState(() => _otpRemainingMs = remaining > 0 ? remaining : 0);
      if (remaining <= 0) {
        _otpTimer?.cancel();
        _otpTimer = null;
      }
    }
    tick();
    _otpTimer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  bool get _otpExpired =>
      _isOtpPhase(widget.status) &&
      widget.otpExpiresAt > 0 &&
      _otpRemainingMs <= 0;

  String get _otpRemainingText {
    final seconds = (_otpRemainingMs / 1000).ceil();
    return '验证码 ${seconds}s 后失效';
  }

  void _startResendCooldown() {
    _resendTimer?.cancel();
    _resendCooldown = 60;
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() => _resendCooldown -= 1);
      if (_resendCooldown <= 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
    _otpTimer?.cancel();
    _resendTimer?.cancel();
    _otpController.dispose();
    super.dispose();
  }

  bool get _isExpired =>
      _locallyExpired || widget.status == ConfirmCardStatus.expired;

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    _expiryTimer = null;

    // 验证码阶段由服务端 pending 有效期决定，不再使用卡片 token 的过期时间。
    if (widget.status == ConfirmCardStatus.awaitingOtp) return;

    final expiresAt = widget.data.expiresAt;
    if (expiresAt <= 0) return;

    final remaining = expiresAt - DateTime.now().millisecondsSinceEpoch;
    if (remaining <= 0) {
      _locallyExpired = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onExpired?.call();
      });
      return;
    }

    _expiryTimer = Timer(Duration(milliseconds: remaining), () {
      if (!mounted) return;
      // 计时器触发前用户已确认并进入验证码阶段，则不判过期。
      if (widget.status == ConfirmCardStatus.awaitingOtp) return;
      setState(() => _locallyExpired = true);
      widget.onExpired?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 8.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 头像
          Container(
            width: 40.w,
            height: 40.w,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6.r),
              color: cs.surfaceContainerHighest,
            ),
            child: Icon(
              Icons.support_agent,
              color: cs.onSurfaceVariant,
              size: 24.sp,
            ),
          ),
          SizedBox(width: 8.w),
          // 卡片内容
          Flexible(
            child: Container(
              padding: EdgeInsets.all(12.w),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12.r),
                border: Border.all(color: cs.outlineVariant.withOpacity(0.4)),
                boxShadow: isDark
                    ? null
                    : [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.04),
                          offset: const Offset(0, 1),
                          blurRadius: 4,
                        ),
                      ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildHeader(),
                  SizedBox(height: 8.h),
                  _buildParams(),
                  SizedBox(height: 8.h),
                  _buildStatusBar(),
                  SizedBox(height: 8.h),
                  _buildActionArea(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        Icon(
          _actionIcon,
          size: 18.sp,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        SizedBox(width: 4.w),
        Flexible(
          child: Text(
            widget.data.displayTitle,
            style: TextStyle(
              fontSize: 15.sp,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildParams() {
    final fields = widget.data.displayFields;
    if (fields.isEmpty) return const SizedBox.shrink();
    return Column(
      children: fields
          .map(
            (field) => Padding(
              padding: EdgeInsets.symmetric(vertical: 2.h),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 64.w,
                    child: Text(
                      field.label,
                      style: TextStyle(
                        fontSize: 12.sp,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      field.value,
                      style: TextStyle(
                        fontSize: 14.sp,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildStatusBar() {
    if (_isExpired) {
      return Text(
        '已过期，请让 AI 重新发起',
        style: TextStyle(
          fontSize: 11.sp,
          color: Theme.of(context).colorScheme.tertiary,
        ),
      );
    }

    switch (widget.status) {
      case ConfirmCardStatus.expired:
        return Text(
          '已过期，请让 AI 重新发起',
          style: TextStyle(
            fontSize: 11.sp,
            color: Theme.of(context).colorScheme.tertiary,
          ),
        );
      case ConfirmCardStatus.loading:
        return Row(
          children: [
            SizedBox(
              width: 12.w,
              height: 12.w,
              child: const CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 6.w),
            Text(
              '处理中...',
              style: TextStyle(
                fontSize: 11.sp,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        );
      case ConfirmCardStatus.failed:
        return Text(
          widget.errorMessage ?? '操作失败',
          style: TextStyle(
            fontSize: 11.sp,
            color: Theme.of(context).colorScheme.error,
          ),
        );
      case ConfirmCardStatus.success:
      case ConfirmCardStatus.cancelled:
      case ConfirmCardStatus.awaitingOtp:
      case ConfirmCardStatus.otpSubmitting:
        return const SizedBox.shrink();
      case ConfirmCardStatus.pending:
        return Text(
          '请在有效期内确认',
          style: TextStyle(
            fontSize: 11.sp,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        );
    }
  }

  Widget _buildActionArea() {
    if (_isExpired) return _buildButtons();
    if (_isOtpPhase(widget.status)) return _buildOtpSection();
    return _buildButtons();
  }

  Widget _buildButtons() {
    final disabled = _isExpired ||
        widget.status == ConfirmCardStatus.loading ||
        widget.status == ConfirmCardStatus.success ||
        widget.status == ConfirmCardStatus.cancelled;
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 44.h,
            child: OutlinedButton(
              onPressed: disabled ? null : widget.onCancel,
              child: Text('取消', style: TextStyle(fontSize: 14.sp)),
            ),
          ),
        ),
        SizedBox(width: 8.w),
        Expanded(
          child: SizedBox(
            height: 44.h,
            child: ElevatedButton(
              onPressed: disabled ? null : widget.onConfirm,
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
              ),
              child: widget.status == ConfirmCardStatus.loading
                  ? SizedBox(
                      width: 16.w,
                      height: 16.w,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Theme.of(context).colorScheme.onPrimary,
                      ),
                    )
                  : Text('确认', style: TextStyle(fontSize: 14.sp)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOtpSection() {
    final submitting = widget.status == ConfirmCardStatus.otpSubmitting;
    final expired = _otpExpired;
    final canSubmit = !submitting &&
        !expired &&
        _otpController.text.length == 6;
    final hasError = widget.errorMessage != null && !_inputEdited;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '请输入 6 位短信验证码',
                style: TextStyle(
                  fontSize: 12.sp,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (widget.otpExpiresAt > 0)
              Text(
                expired ? '验证码已失效' : _otpRemainingText,
                style: TextStyle(
                  fontSize: 11.sp,
                  color: expired
                      ? Theme.of(context).colorScheme.error
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        SizedBox(height: 6.h),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44.h,
                child: TextField(
                  controller: _otpController,
                  enabled: !submitting,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  maxLength: 6,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  onChanged: (_) {
                    setState(() => _inputEdited = true);
                    widget.onOtpChanged?.call();
                  },
                  onSubmitted: canSubmit
                      ? (_) => widget.onSubmitOtp?.call(_otpController.text)
                      : null,
                  style: TextStyle(
                    fontSize: 16.sp,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    isDense: true,
                    hintText: '验证码',
                    hintStyle: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10.w,
                      vertical: 8.h,
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
            ),
            SizedBox(width: 8.w),
            SizedBox(
              height: 44.h,
              child: ElevatedButton(
                onPressed: canSubmit
                    ? () => widget.onSubmitOtp?.call(_otpController.text)
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                ),
                child: submitting
                    ? SizedBox(
                        width: 16.w,
                        height: 16.w,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Theme.of(context).colorScheme.onPrimary,
                        ),
                      )
                    : Text('提交', style: TextStyle(fontSize: 14.sp)),
              ),
            ),
          ],
        ),
        SizedBox(height: 2.h),
        Row(
          children: [
            TextButton(
              onPressed: submitting || _resendCooldown > 0
                  ? null
                  : () {
                      _startResendCooldown();
                      widget.onResendOtp?.call();
                    },
              child: Text(
                _resendCooldown > 0
                    ? '重新发送(${_resendCooldown}s)'
                    : '重新发送',
                style: TextStyle(fontSize: 12.sp),
              ),
            ),
            const Spacer(),
            TextButton(
              onPressed: submitting ? null : widget.onCancel,
              child: Text('取消', style: TextStyle(fontSize: 12.sp)),
            ),
          ],
        ),
        if (hasError) ...[
          SizedBox(height: 4.h),
          Text(
            widget.errorMessage!,
            style: TextStyle(
              fontSize: 11.sp,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ],
      ],
    );
  }

  IconData get _actionIcon {
    switch (widget.data.action) {
      case 'withdraw':
        return Icons.account_balance;
      case 'claim_coupon':
        return Icons.card_giftcard;
      case 'redeem_code':
        return Icons.vpn_key;
      case 'draw':
        return Icons.casino;
      case 'delete_address':
        return Icons.delete;
      default:
        return Icons.description;
    }
  }
}
