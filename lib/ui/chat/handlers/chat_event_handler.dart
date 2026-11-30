import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxdart/rxdart.dart';

import 'package:flutter_app/core/services/socket/socket_service.dart';
import 'package:flutter_app/ui/chat/services/database/local_database_service.dart';
import 'package:flutter_app/ui/chat/providers/conversation_provider.dart';
import 'package:flutter_app/core/api/lucky_api.dart';
import 'package:flutter_app/core/constants/socket_events.dart';

import '../models/ai_action_model.dart';
import '../models/conversation.dart';
import '../providers/chat_view_model.dart';
import '../repository/message_repository.dart';

class ChatEventHandler {
  final String conversationId;
  final Ref _ref;
  final SocketService _socketService;
  final String _currentUserId;

  StreamSubscription? _msgSub, _readStatusSub, _recallSub, _aiSub;
  StreamSubscription? _connectSub;
  StreamSubscription? _debounceSub;

  final _readReceiptSubject = PublishSubject<void>();
  final Set<String> _processedMsgIds = {};

  int _maxReadSeqId = 0;

  // DirectChatSettingsPage [关键修复 1] 销毁标记位，防止异步回调导致崩溃
  bool _isDisposed = false;

  ChatEventHandler(
    this.conversationId,
    this._ref,
    this._socketService,
    this._currentUserId,
  );

  void init() {
    debugPrint(
      "💬 [ChatEventHandler] Initializing for conversation: $conversationId",
    );
    debugPrint("💬 [ChatEventHandler] Current user ID: $_currentUserId");
    debugPrint(
      "💬 [ChatEventHandler] Socket service available: ${_socketService != null}",
    );
    debugPrint(
      "💬 [ChatEventHandler] Socket connected: ${_socketService?.isConnected}",
    );

    _setupSubscriptions();
    _setupReadReceiptDebounce();
    _setupJoinRoomLogic();

    // 进入会话时补拉一次未完成的确认卡片：ai_confirm 只发一次，
    // 用户不在页面或事件在途丢失时没有别的补偿路径。
    Future.microtask(_recoverPendingCard);

    Future.microtask(() => markAsRead());
    debugPrint("💬 [ChatEventHandler] Initialization completed");
  }

  /// Test seam: wire subscriptions and room-join logic without network/DB writes.
  @visibleForTesting
  void initForTest() {
    _setupSubscriptions();
    _setupJoinRoomLogic();
    Future.microtask(_recoverPendingCard);
  }

  void dispose() {
    debugPrint("[ChatEventHandler] Disposing: $conversationId");
    // DirectChatSettingsPage [关键修复 2] 立即设为 true，阻断后续异步执行
    _isDisposed = true;

    try {
      _socketService.socket?.emit(SocketEvents.leaveChat, {
        'conversationId': conversationId,
      });
    } catch (_) {}

    _msgSub?.cancel();
    _readStatusSub?.cancel();
    _recallSub?.cancel();
    _aiSub?.cancel();
    _connectSub?.cancel();
    _debounceSub?.cancel();
    _readReceiptSubject.close();
  }

  // ===========================================================================
  // Join Room & Socket Logic
  // ===========================================================================

  void _setupJoinRoomLogic() {
    if (_isDisposed) return;

    // The underlying IO.Socket instance may be replaced on token refresh.
    // Listen to the service-level signal instead of one socket instance.
    _connectSub = _socketService.onConnected.listen((_) {
      if (_isDisposed) return;
      debugPrint(" [WS] Socket reconnected, re-joining room: $conversationId");
      _joinRoom(triggerSync: true);
      // 重连时同样补拉：断线期间到达的 ai_confirm 已经丢了。
      Future.microtask(_recoverPendingCard);
    });

    if (_socketService.socket?.connected == true) {
      _joinRoom(triggerSync: false);
    }
  }

  void _joinRoom({bool triggerSync = false}) {
    if (_isDisposed) return;
    try {
      _socketService.socket?.emit(SocketEvents.joinChat, {
        'conversationId': conversationId,
      });

      if (triggerSync) {
        Future.microtask(() {
          if (_isDisposed) return;
          try {
            final notifier = _ref.read(
              chatViewModelProvider(conversationId).notifier,
            );
            notifier.performIncrementalSync();
          } catch (e) {
            debugPrint(" [WS-Path] Trigger sync failed: $e");
          }
        });
      }
    } catch (e) {
      debugPrint(" [WS] Join room failed: $e");
    }
  }

  void _setupSubscriptions() {
    _msgSub = _socketService.chatMessageStream.listen(_onSocketMessage);
    _readStatusSub = _socketService.readStatusStream.listen(
      _onReadStatusUpdate,
    );
    _recallSub = _socketService.recallEventStream.listen(_onMessageRecalled);
    _aiSub = _socketService.aiEventStream.listen(_onAiEvent);
  }

  /// 请求 view model 从服务端补拉未完成动作。仅尽力而为：失败只记日志。
  ///
  /// 卡片状态机与网关都在 view model 里，这里只负责在正确的时机触发。
  void _recoverPendingCard() {
    if (_isDisposed) return;
    try {
      final notifier = _ref.read(
        chatViewModelProvider(conversationId).notifier,
      );
      notifier.recoverPendingCard().catchError((Object e) {
        debugPrint('[ChatEventHandler] Recover pending card failed: $e');
      });
    } catch (e) {
      debugPrint('[ChatEventHandler] Recover pending card unavailable: $e');
    }
  }

  // ===========================================================================
  // Event Handling
  // ===========================================================================

  void _onSocketMessage(Map<String, dynamic> data) async {
    if (_isDisposed) return;
    final msg = SocketMessage.fromJson(data);

    if (msg.conversationId != conversationId) return;

    // 去重：同一个 msg.id 只处理一次
    if (_processedMsgIds.contains(msg.id)) return;
    _processedMsgIds.add(msg.id);

    // 允许通话结束系统消息通过 (type 99)，但跳过已读上报
    // 通话结束消息是系统消息，不需要触发已读上报
    if (msg.type == 99) {
      // 通话结束系统消息直接返回，不触发已读上报逻辑
      return;
    }

    if (msg.senderId != _currentUserId) {
      if (!_readReceiptSubject.isClosed) {
        _readReceiptSubject.add(null);
      }
      await LocalDatabaseService().clearUnreadCount(conversationId);
    }
  }

  void _onReadStatusUpdate(SocketReadEvent event) async {
    if (_isDisposed) return;
    if (event.lastReadSeqId > _maxReadSeqId) {
      _maxReadSeqId = event.lastReadSeqId;
      await LocalDatabaseService().markMessagesAsRead(
        conversationId,
        _maxReadSeqId,
      );
    }
  }

  void _onMessageRecalled(SocketRecallEvent event) async {
    if (_isDisposed) return;
    if (event.conversationId != conversationId) return;
    final tip = event.isSelf
        ? "You unsent a message"
        : "This message was unsent";
    await LocalDatabaseService().doLocalRecall(event.messageId, tip);
    _updateListSnapshot(tip, DateTime.now().millisecondsSinceEpoch);
  }

  /// AI 回复累积 buffer（Socket `ai_token` 累积，`ai_done` 后写 DB）
  String _aiResponseBuffer = '';
  String _lastAiStep = '';

  /// Push streaming update to ChatViewModel for typing effect
  void _updateAiStreaming() {
    try {
      final notifier = _ref.read(
        chatViewModelProvider(conversationId).notifier,
      );
      notifier.updateAiToken('');
      // Force a minimal state refresh so UI rebuilds with latest buffer
      notifier.updateAiToken('');
    } catch (_) {}
  }

  void _onAiEvent(Map<String, dynamic> payload) {
    if (_isDisposed) return;
    final type = payload['type'] as String?;
    final data = payload['data'] as Map<String, dynamic>?;
    if (type == null || data == null) return;

    // AI 事件走用户私有房间：同一账号双开两个聊天页时，事件会同时到达
    // 两个 handler。带 conversationId 的事件必须按会话过滤，避免串卡。
    final eventConversationId = data['conversationId']?.toString();
    if (eventConversationId != null &&
        eventConversationId.isNotEmpty &&
        eventConversationId != conversationId) {
      return;
    }

    try {
      final vmNotifier = _ref.read(
        chatViewModelProvider(conversationId).notifier,
      );

      switch (type) {
        case SocketEvents.aiToken:
          final token = data['content'] as String? ?? '';
          _aiResponseBuffer += token;
          vmNotifier.updateAiToken(token);
          debugPrint(
            '[ChatEventHandler] AI token: "$token" (buffer=${_aiResponseBuffer.length} chars)',
          );
          break;

        case SocketEvents.aiStep:
          {
            final step = data['step'] as String? ?? '';
            final tool = data['tool'] as String?;
            debugPrint(
              '[ChatEventHandler] AI step: step=$step, tool=$tool, content=${data['content']}',
            );
            if (step == 'tool_start' && tool != null) {
              _lastAiStep = tool;
              vmNotifier.updateAiStatusText(tool);
            } else if (step == 'tool_end') {
              _lastAiStep = '';
              vmNotifier.updateAiStatusText('');
            } else if (step == 'thinking' && data['content'] != null) {
              vmNotifier.updateAiStatusText(data['content'] as String);
            }
            break;
          }

        case SocketEvents.aiDone:
          debugPrint(
            '[ChatEventHandler] AI done, ${_aiResponseBuffer.length} chars streamed',
          );
          vmNotifier.clearAiStreaming();
          // AI 回复改走 CHAT_MESSAGE 通道（公共流水线），不再手动保存
          _aiResponseBuffer = '';
          _lastAiStep = '';
          break;

        case SocketEvents.aiTransfer:
          debugPrint('[ChatEventHandler] AI transfer requested');
          vmNotifier.clearAiStreaming();
          _saveAiMessage(
            _aiResponseBuffer,
            messageId: data['id'] as String?,
            seqId: data['seqId'] as int?,
          );
          _aiResponseBuffer = '';
          _lastAiStep = '';
          vmNotifier.setHandoffBanner(
            data['mode'] == 'offline'
                ? '客服暂时不在线，可以先留言，我们会尽快联系您'
                : '已转人工，客服会尽快回复',
          );
          _updateListSnapshot(
            data['mode'] == 'offline' ? '客服暂时不在线' : '已转人工',
            DateTime.now().millisecondsSinceEpoch,
          );
          break;

        case SocketEvents.aiHandoffReturned:
          debugPrint('[ChatEventHandler] AI handoff returned');
          vmNotifier.clearAiStreaming();
          vmNotifier.setHandoffBanner('人工服务已结束，AI 继续');
          _aiResponseBuffer = '';
          _lastAiStep = '';
          _updateListSnapshot(
            'AI 继续为您服务',
            DateTime.now().millisecondsSinceEpoch,
          );
          break;

        case SocketEvents.aiError:
          final error = data['content'] as String? ?? 'AI error';
          debugPrint('[ChatEventHandler] AI error: $error');
          vmNotifier.clearAiStreaming();
          _aiResponseBuffer = '';
          _lastAiStep = '';
          _updateListSnapshot(
            'AI service error',
            DateTime.now().millisecondsSinceEpoch,
          );
          break;
        case SocketEvents.aiConfirm:
          final confirmData = AiConfirmData.fromJson(
            Map<String, dynamic>.from(data as Map),
          );
          vmNotifier.setConfirm(confirmData);
          break;

        case SocketEvents.aiActionResult:
          final result = AiActionResult.fromJson(
            Map<String, dynamic>.from(data as Map),
          );
          debugPrint(
            '[ChatEventHandler] AI action result: action=${result.action}, '
            'success=${result.success}, message=${result.message}',
          );
          vmNotifier.handleActionResult(result);
          // 结果消息由服务端落 ChatMessage 后走统一消息通道，这里不再本地写一份，
          // 否则会出现两条一样的消息。
          _aiResponseBuffer = '';
          _lastAiStep = '';
          break;
      }
    } catch (_) {
      // ChatViewModel may not be available yet; fallback to DB-only path
      _onAiEventFallback(type, data);
    }
  }

  /// Fallback: DB-only path when ChatViewModel is not available
  void _onAiEventFallback(String type, Map<String, dynamic> data) {
    switch (type) {
      case SocketEvents.aiToken:
        final token = data['content'] as String? ?? '';
        _aiResponseBuffer += token;
        break;
      case SocketEvents.aiDone:
        // AI 回复改走 CHAT_MESSAGE 通道（公共流水线）
        // 不再手动保存，避免和 pipeline 重复写入
        _aiResponseBuffer = '';
        break;
      case SocketEvents.aiTransfer:
        _saveAiMessage(
          _aiResponseBuffer,
          messageId: data['id'] as String?,
          seqId: data['seqId'] as int?,
        );
        _aiResponseBuffer = '';
        break;
      case SocketEvents.aiError:
        _aiResponseBuffer = '';
        break;
      case SocketEvents.aiActionResult:
        final message = data['message']?.toString() ?? '';
        if (message.isNotEmpty) _saveAiMessage(message);
        break;
    }
  }

  /// 把 AI 完整回复写入本地 DB（供 ChatViewModel 的 DB 流消费）
  Future<void> _saveAiMessage(
    String content, {
    String? messageId,
    int? seqId,
  }) async {
    if (content.isEmpty) return;
    if (_isDisposed) return;
    try {
      await LocalDatabaseService().saveAiMessage(
        conversationId: conversationId,
        content: content,
        messageId: messageId,
        seqId: seqId,
      );
    } catch (e) {
      debugPrint('[ChatEventHandler] Failed to save AI message: $e');
    }
  }

  // ===========================================================================
  // Read Receipt Logic
  // ===========================================================================

  void _setupReadReceiptDebounce() {
    _debounceSub = _readReceiptSubject
        .debounceTime(const Duration(milliseconds: 500))
        .listen((_) {
          if (_isDisposed) return;
          markAsRead();
        });
  }

  Future<void> markAsRead() async {
    if (_isDisposed) return;

    try {
      // 1. UI 乐观更新
      _ref.read(conversationListProvider.notifier).clearUnread(conversationId);

      // 2. 获取最大 SeqId
      final maxSeqId = await LocalDatabaseService().getMaxSeqId(conversationId);

      // DirectChatSettingsPage [关键修复 4] 中途拦截：查数据库可能耗时，在此期间可能已销毁
      if (_isDisposed) return;

      await LocalDatabaseService().markMessagesAsRead(
        conversationId,
        maxSeqId ?? 0,
      );

      if (maxSeqId != null) {
        // DirectChatSettingsPage [关键修复 5] 发起 Api 前检查会话是否还存在（解决被踢后上报 403 问题）
        final conversation = await _ref
            .read(messageRepositoryProvider)
            .getConversation(conversationId);
        if (conversation == null || _isDisposed) return;

        await Api.messageMarkAsReadApi(
          MessageMarkReadRequest(
            conversationId: conversationId,
            maxSeqId: maxSeqId,
          ),
        );
      }
    } catch (e) {
      // DirectChatSettingsPage [关键修复 6] 销毁期间的错误静默处理，避免日志飘红
      if (_isDisposed) return;
      debugPrint(" [MarkRead] Read report failed: $e");
    }
  }

  void _updateListSnapshot(String text, int time) {
    if (_isDisposed) return;
    try {
      _ref
          .read(conversationListProvider.notifier)
          .updateLocalItem(
            conversationId: conversationId,
            lastMsgContent: text,
            lastMsgTime: time,
          );
    } catch (_) {}
  }
}
