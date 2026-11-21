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
  final String? errorMessage;

  const AiConfirmCard({
    super.key,
    required this.data,
    required this.status,
    required this.onConfirm,
    required this.onCancel,
    this.onSubmitOtp,
    this.onExpired,
    this.errorMessage,
  });

  @override
  State<AiConfirmCard> createState() => _AiConfirmCardState();
}

class _AiConfirmCardState extends State<AiConfirmCard> {
  Timer? _expiryTimer;
  bool _locallyExpired = false;
  final TextEditingController _otpController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _scheduleExpiry();
  }

  @override
  void didUpdateWidget(covariant AiConfirmCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data.confirmToken != widget.data.confirmToken ||
        oldWidget.data.expiresAt != widget.data.expiresAt) {
      _locallyExpired = false;
      _otpController.clear();
      _scheduleExpiry();
      return;
    }

    // 已进入验证码阶段：卡片 token 的 60s 有效期不再约束 OTP。
    // 服务端 pending 任务有自己的有效期（≥ OTP 有效期），到点由提交结果反馈。
    if (widget.status == ConfirmCardStatus.awaitingOtp &&
        oldWidget.status != ConfirmCardStatus.awaitingOtp) {
      _expiryTimer?.cancel();
      _expiryTimer = null;
      _locallyExpired = false;
    }
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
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
              color: const Color(0xFFF5F5F5),
            ),
            child: Icon(
              Icons.support_agent,
              color: const Color(0xFF9E9E9E),
              size: 24.sp,
            ),
          ),
          SizedBox(width: 8.w),
          // 卡片内容
          Flexible(
            child: Container(
              padding: EdgeInsets.all(12.w),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12.r),
                boxShadow: [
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
        Icon(_actionIcon, size: 18.sp),
        SizedBox(width: 4.w),
        Flexible(
          child: Text(
            widget.data.displayTitle,
            style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.bold),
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
                      style: TextStyle(fontSize: 12.sp, color: Colors.grey[500]),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      field.value,
                      style: TextStyle(fontSize: 13.sp, color: Colors.black87),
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
        style: TextStyle(fontSize: 11.sp, color: Colors.orange),
      );
    }

    switch (widget.status) {
      case ConfirmCardStatus.expired:
        return Text(
          '已过期，请让 AI 重新发起',
          style: TextStyle(fontSize: 11.sp, color: Colors.orange),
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
              style: TextStyle(fontSize: 11.sp, color: Colors.grey[500]),
            ),
          ],
        );
      case ConfirmCardStatus.failed:
        return Text(
          widget.errorMessage ?? '操作失败',
          style: TextStyle(fontSize: 11.sp, color: Colors.red),
        );
      case ConfirmCardStatus.success:
      case ConfirmCardStatus.cancelled:
      case ConfirmCardStatus.awaitingOtp:
        return const SizedBox.shrink();
      case ConfirmCardStatus.pending:
        return Text(
          '请在有效期内确认',
          style: TextStyle(fontSize: 11.sp, color: Colors.grey[400]),
        );
    }
  }

  Widget _buildActionArea() {
    if (_isExpired) return _buildButtons();
    if (widget.status == ConfirmCardStatus.awaitingOtp) return _buildOtpSection();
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
            height: 36.h,
            child: OutlinedButton(
              onPressed: disabled ? null : widget.onCancel,
              child: Text('取消', style: TextStyle(fontSize: 13.sp)),
            ),
          ),
        ),
        SizedBox(width: 8.w),
        Expanded(
          child: SizedBox(
            height: 36.h,
            child: ElevatedButton(
              onPressed: disabled ? null : widget.onConfirm,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF95EC69),
                foregroundColor: Colors.black87,
              ),
              child: Text('确认', style: TextStyle(fontSize: 13.sp)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOtpSection() {
    final canSubmit = _otpController.text.length == 6;
    final hasError =
        widget.errorMessage != null && widget.errorMessage!.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '请输入 6 位短信验证码',
          style: TextStyle(fontSize: 11.sp, color: Colors.grey[600]),
        ),
        SizedBox(height: 6.h),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 40.h,
                child: TextField(
                  controller: _otpController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  onChanged: (_) => setState(() {}),
                  style: TextStyle(fontSize: 14.sp),
                  decoration: InputDecoration(
                    counterText: '',
                    isDense: true,
                    hintText: '验证码',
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
              height: 40.h,
              child: ElevatedButton(
                onPressed:
                    canSubmit ? () => widget.onSubmitOtp?.call(_otpController.text) : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF95EC69),
                  foregroundColor: Colors.black87,
                ),
                child: Text('提交', style: TextStyle(fontSize: 13.sp)),
              ),
            ),
          ],
        ),
        if (hasError) ...[
          SizedBox(height: 4.h),
          Text(
            widget.errorMessage!,
            style: TextStyle(fontSize: 11.sp, color: Colors.red),
          ),
        ],
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: widget.onCancel,
            child: Text('取消', style: TextStyle(fontSize: 12.sp)),
          ),
        ),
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
