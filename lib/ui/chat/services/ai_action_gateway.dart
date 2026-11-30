import 'package:dio/dio.dart';
import 'package:flutter_app/core/api/lucky_api.dart';

import '../models/ai_action_model.dart';

/// 面向用户的确认动作错误（消息可直接展示）。
class AiActionException implements Exception {
  final String message;

  const AiActionException(this.message);

  @override
  String toString() => message;
}

/// 确认卡片的网络边界，便于在测试中替换。
abstract class AiActionGateway {
  Future<AiConfirmResponse> confirm(String token);

  Future<AiConfirmResponse> confirmWithOtp(String code);

  /// [requestId] 仅在取消恢复出的待输码卡（令牌已被消费）时需要。
  Future<void> cancel(String token, {String? requestId});

  Future<AiConfirmResponse> resendOtp();

  /// 拉取本会话未完成的动作；返回 null 表示没有可恢复的卡片。
  Future<AiPendingConfirm?> recoverPending(String conversationId);
}

class ApiAiActionGateway implements AiActionGateway {
  const ApiAiActionGateway();

  @override
  Future<AiConfirmResponse> confirm(String token) async {
    try {
      return await Api.confirmAiAction(token);
    } catch (e) {
      throw AiActionException(_messageOf(e));
    }
  }

  @override
  Future<AiConfirmResponse> confirmWithOtp(String code) async {
    try {
      return await Api.confirmAiActionOtp(code);
    } catch (e) {
      throw AiActionException(_messageOf(e));
    }
  }

  @override
  Future<void> cancel(String token, {String? requestId}) async {
    try {
      await Api.cancelAiAction(token, requestId: requestId);
    } catch (e) {
      throw AiActionException(_messageOf(e));
    }
  }

  @override
  Future<AiConfirmResponse> resendOtp() async {
    try {
      return await Api.resendAiActionOtp();
    } catch (e) {
      throw AiActionException(_messageOf(e));
    }
  }

  @override
  Future<AiPendingConfirm?> recoverPending(String conversationId) async {
    try {
      return await Api.recoverPendingAiAction(conversationId);
    } catch (e) {
      throw AiActionException(_messageOf(e));
    }
  }

  String _messageOf(Object error) {
    if (error is AiActionException) return error.message;
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map) {
        final message = data['errorMsg'] ?? data['message'];
        if (message != null && message.toString().isNotEmpty) {
          return message.toString();
        }
      }
      if (error.message != null && error.message!.isNotEmpty) {
        return error.message!;
      }
    }
    return error.toString();
  }
}
