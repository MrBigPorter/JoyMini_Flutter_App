/// 服务端渲染的确认卡片字段（label + value）
class AiConfirmField {
  final String label;
  final String value;

  const AiConfirmField({required this.label, required this.value});

  factory AiConfirmField.fromJson(Map<String, dynamic> json) {
    return AiConfirmField(
      label: json['label']?.toString() ?? '',
      value: json['value']?.toString() ?? '',
    );
  }
}

/// 确认卡片数据（从 AI_CONFIRM 事件解析）
///
/// 新协议由服务端提供 [title] + [fields]，客户端只做通用渲染；
/// 旧协议只有 [summary]，此时通过 [displayTitle] / [displayFields] 回退。
class AiConfirmData {
  final String? conversationId;
  final String action;
  final String? title;
  final List<AiConfirmField> fields;
  final Map<String, dynamic> summary;
  final String confirmToken;
  final int expiresAt;
  final String? requestId;
  final bool needsOtp;

  AiConfirmData({
    required this.action,
    this.conversationId,
    this.title,
    this.fields = const [],
    this.summary = const {},
    required this.confirmToken,
    this.expiresAt = 0,
    this.requestId,
    this.needsOtp = false,
  });

  factory AiConfirmData.fromJson(Map<String, dynamic> json) {
    final rawFields = json['fields'];
    final parsedFields = <AiConfirmField>[];
    if (rawFields is List) {
      for (final raw in rawFields) {
        if (raw is Map) {
          final field = AiConfirmField.fromJson(Map<String, dynamic>.from(raw));
          if (field.label.isNotEmpty || field.value.isNotEmpty) {
            parsedFields.add(field);
          }
        }
      }
    }

    final rawSummary = json['summary'];
    return AiConfirmData(
      conversationId: json['conversationId']?.toString(),
      action: json['action']?.toString() ?? '',
      title: json['title']?.toString(),
      fields: parsedFields,
      summary: rawSummary is Map
          ? Map<String, dynamic>.from(rawSummary)
          : const {},
      confirmToken: json['confirmToken']?.toString() ?? '',
      expiresAt: (json['expiresAt'] as num?)?.toInt() ?? 0,
      requestId: json['requestId']?.toString(),
      needsOtp: json['needsOtp'] == true,
    );
  }

  /// 卡片标题：优先使用服务端渲染值，旧协议回退到动作映射。
  String get displayTitle {
    final serverTitle = title?.trim();
    if (serverTitle != null && serverTitle.isNotEmpty) return serverTitle;
    switch (action) {
      case 'withdraw':
        return '提现确认';
      case 'claim_coupon':
        return '领券确认';
      case 'redeem_code':
        return '兑换码确认';
      case 'draw':
        return '抽奖确认';
      case 'delete_address':
        return '删除地址确认';
      default:
        return '操作确认';
    }
  }

  /// 卡片字段：优先使用服务端渲染值，旧协议回退到 summary 映射。
  List<AiConfirmField> get displayFields {
    if (fields.isNotEmpty) return fields;
    return _legacyFields;
  }

  List<AiConfirmField> get _legacyFields {
    List<AiConfirmField> rows;
    switch (action) {
      case 'withdraw':
        rows = [
          AiConfirmField(
            label: '金额',
            value: summary['amount']?.toString() ?? '',
          ),
          AiConfirmField(
            label: '渠道',
            value: summary['channel']?.toString() ?? '',
          ),
        ];
        break;
      case 'claim_coupon':
        rows = [
          AiConfirmField(
            label: '优惠券',
            value: summary['couponId']?.toString() ?? '',
          ),
        ];
        break;
      case 'redeem_code':
        rows = [
          AiConfirmField(
            label: '兑换码',
            value: summary['code']?.toString() ?? '',
          ),
        ];
        break;
      case 'draw':
        rows = [
          AiConfirmField(
            label: '抽奖券',
            value: summary['ticketId']?.toString() ?? '',
          ),
        ];
        break;
      case 'delete_address':
        rows = [
          AiConfirmField(
            label: '地址',
            value: summary['addressId']?.toString() ?? '',
          ),
        ];
        break;
      default:
        return const [];
    }
    return rows.where((r) => r.value.isNotEmpty).toList();
  }
}

/// 确认端点响应（/confirm 与 /confirm/otp）
class AiConfirmResponse {
  final bool needOtp;
  final bool success;
  final String? message;
  /// 验证码有效期（epoch ms）；0 表示服务端未返回。
  final int otpExpiresAt;

  const AiConfirmResponse({
    this.needOtp = false,
    this.success = true,
    this.message,
    this.otpExpiresAt = 0,
  });

  factory AiConfirmResponse.fromJson(Map<String, dynamic> json) {
    final needOtp = json['needOtp'] == true;
    final rawSuccess = json['success'];
    return AiConfirmResponse(
      needOtp: needOtp,
      success: rawSuccess is bool ? rawSuccess : !needOtp,
      message: json['message']?.toString() ?? json['msg']?.toString(),
      otpExpiresAt: (json['otpExpiresAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 操作结果数据（从 AI_ACTION_RESULT 事件解析）
class AiActionResult {
  final String action;
  final bool success;
  final String message;

  AiActionResult({
    required this.action,
    required this.success,
    required this.message,
  });

  factory AiActionResult.fromJson(Map<String, dynamic> json) {
    return AiActionResult(
      action: json['action']?.toString() ?? '',
      success: json['success'] == true,
      message: json['message']?.toString() ?? '',
    );
  }
}

/// 服务端可恢复的未完成动作（GET /ai/customer/confirm/pending）
///
/// socket 事件只发一次，丢失或用户重进会话时靠这个模型把卡片补回来。
/// 两种状态：
///   - `CONFIRM_CREATED`：带新的 `confirmToken`，客户端按普通确认卡展示；
///   - `CONFIRMED`：提现已确认、正在等短信验证码，不带令牌，直接进输码态。
class AiPendingConfirm {
  /// 服务端动作状态：`CONFIRM_CREATED` 或 `CONFIRMED`。
  final String status;

  /// 卡片内容（title / fields / summary / needsOtp 等与服务端事件同形）。
  final AiConfirmData card;

  /// 验证码有效期（epoch ms）；仅 `CONFIRMED` 有值，0 表示未提供。
  final int otpExpiresAt;

  const AiPendingConfirm({
    required this.status,
    required this.card,
    this.otpExpiresAt = 0,
  });

  factory AiPendingConfirm.fromJson(Map<String, dynamic> json) {
    return AiPendingConfirm(
      status: json['status']?.toString() ?? 'CONFIRM_CREATED',
      card: AiConfirmData.fromJson(json),
      otpExpiresAt: _toMillis(json['otpExpiresAt']),
    );
  }

  /// 解析恢复端点的整个响应体 `{ pending: null | {...} }`。
  ///
  /// 无未完成动作时返回 null；响应形状异常同样按空处理，避免把坏数据
  /// 渲染成一张不可点击的卡。
  static AiPendingConfirm? fromResponse(dynamic raw) {
    final map =
        raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
    final pending = map['pending'];
    if (pending is! Map) return null;
    return AiPendingConfirm.fromJson(Map<String, dynamic>.from(pending));
  }

  /// 已确认、等待用户输入短信验证码。
  bool get awaitingOtp => status == 'CONFIRMED';

  /// 时间字段容错：服务端历史上可能返回 epoch ms 或 ISO 串。
  static int _toMillis(dynamic raw) {
    if (raw is num) return raw.toInt();
    if (raw is String && raw.isNotEmpty) {
      return DateTime.tryParse(raw)?.millisecondsSinceEpoch ?? 0;
    }
    return 0;
  }
}

/// 卡片生命周期状态
enum ConfirmCardStatus {
  pending, // 等待用户操作
  expired, // 已过期
  loading, // 确认中（调 API 中）
  awaitingOtp, // 已确认，等待用户输入短信验证码
  otpSubmitting, // 验证码提交中
  success, // 操作成功
  failed, // 操作失败
  cancelled, // 用户取消
}
