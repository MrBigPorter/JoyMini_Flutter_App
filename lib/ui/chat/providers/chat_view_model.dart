import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_app/core/api/lucky_api.dart';
import 'package:flutter_app/core/store/user_store.dart';
import '../models/chat_ui_model.dart';
import '../models/conversation.dart';
import '../providers/conversation_provider.dart';
import '../repository/message_repository.dart';
import '../services/ai_action_gateway.dart';
import '../services/database/local_database_service.dart';
import '../models/ai_action_model.dart';

class ChatListState {
  final List<ChatUiModel> messages;
  final bool isLoadingMore;
  final bool isInitializing;
  final bool hasMore;

  // AI streaming state (for SUPPORT/AI conversations)
  final bool isAiStreaming;
  final String currentAiToken;
  final String aiStatusText;
  final AiConfirmData? confirmData;
  final ConfirmCardStatus confirmCardStatus;
  final String? confirmErrorMessage;
  /// 提现验证码有效期（epoch ms）；0 表示不适用。
  final int confirmOtpExpiresAt;
  /// 人工交接横幅：null=不显示；文案由事件设置。
  final String? handoffBanner;

  ChatListState({
    this.messages = const [],
    this.isLoadingMore = false,
    this.isInitializing = false,
    this.hasMore = true,
    this.isAiStreaming = false,
    this.currentAiToken = '',
    this.aiStatusText = '',
    this.confirmData = null,
    this.confirmCardStatus = ConfirmCardStatus.pending,
    this.confirmErrorMessage = null,
    this.confirmOtpExpiresAt = 0,
    this.handoffBanner,
  });

  ChatListState copyWith({
    List<ChatUiModel>? messages,
    bool? isLoadingMore,
    bool? isInitializing,
    bool? hasMore,
    bool? isAiStreaming,
    String? currentAiToken,
    String? aiStatusText,
    AiConfirmData? confirmData,
    ConfirmCardStatus? confirmCardStatus,
    String? confirmErrorMessage,
    int? confirmOtpExpiresAt,
    String? handoffBanner,
    bool clearHandoffBanner = false,
    bool clearAiError = false,
    bool clearConfirm = false,
  }) {
    return ChatListState(
      messages: messages ?? this.messages,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      isInitializing: isInitializing ?? this.isInitializing,
      hasMore: hasMore ?? this.hasMore,
      isAiStreaming: isAiStreaming ?? this.isAiStreaming,
      currentAiToken: currentAiToken ?? this.currentAiToken,
      aiStatusText: aiStatusText ?? this.aiStatusText,
      confirmData: clearConfirm ? null : (confirmData ?? this.confirmData),
      confirmCardStatus: confirmCardStatus ?? this.confirmCardStatus,
      confirmErrorMessage: clearAiError
          ? null
          : (confirmErrorMessage ?? this.confirmErrorMessage),
      confirmOtpExpiresAt: clearConfirm
          ? 0
          : (confirmOtpExpiresAt ?? this.confirmOtpExpiresAt),
      handoffBanner: clearHandoffBanner
          ? null
          : (handoffBanner ?? this.handoffBanner),
    );
  }
}

class ChatViewModel extends StateNotifier<ChatListState> {
  final String conversationId;
  final Ref ref;
  final AiActionGateway _gateway;

  late final MessageRepository _repo;

  // DB service handles stream watching while Repo handles data persistence and business logic
  final LocalDatabaseService _dbService = LocalDatabaseService();

  StreamSubscription? _subscription;
  int _currentLimit = 50;
  bool _otpSubmitting = false;

  ChatViewModel(
    this.conversationId,
    this.ref, {
    AiActionGateway? gateway,
    bool autoInit = true,
  }) : _gateway = gateway ?? const ApiAiActionGateway(),
       super(ChatListState()) {
    _repo = ref.read(messageRepositoryProvider);
    if (autoInit) _init();
  }

  void _init() async {
    // Step 0: Ensure database is initialized before any DB operations
    // Without this, getHistory() and performIncrementalSync() silently fail
    // when entering ChatPage directly (e.g. via CustomerServiceHelper.startChat())
    // without first going through ConversationList which initializes the DB.
    try {
      final currentUserId = ref.read(userProvider)?.id;
      if (currentUserId != null) {
        await _repo.initDatabase(currentUserId);
      }
    } catch (_) {}

    // Step 1: Pre-warm from local DB immediately so the first frame renders real content
    // instead of an empty skeleton. This eliminates the blank-screen-with-spinner on entry.
    try {
      final cached = await _repo.getHistory(
        conversationId: conversationId,
        limit: _currentLimit,
      );
      if (cached.isNotEmpty && mounted) {
        state = state.copyWith(messages: cached);
      }
    } catch (_) {}

    // Step 2: Subscribe to reactive stream for ongoing real-time updates
    _subscribeToStream();

    // Step 3: Background network sync (WeChat-style: content visible, AppBar spinner indicates sync)
    performIncrementalSync();
  }

  /// Listens to local database changes to update the UI reactively
  void _subscribeToStream() {
    _subscription?.cancel();
    _subscription = _dbService
        .watchMessages(conversationId, limit: _currentLimit)
        .listen((msgs) {
          if (mounted) {
            state = state.copyWith(messages: msgs);
          }
        });
  }

  // ============================================================
  // Core: Incremental Sync Algorithm (Gap Detection & Healing)
  // ============================================================

  int _syncRetryCount = 0;
  static const int _maxSyncRetries = 3;

  /// Synchronizes local message history with the server, filling missing sequence gaps
  Future<void> performIncrementalSync() async {
    if (!mounted) return;
    if (state.isInitializing) return;

    // Lock synchronization process
    state = state.copyWith(isInitializing: true);

    try {
      // 1. Retrieve the highest known SeqId in the local database
      final localMaxSeqId = await _repo.getMaxSeqId(conversationId);

      // 2. Fetch the latest page of messages from the server
      final response = await Api.chatMessagesApi(
        MessageHistoryRequest(
          conversationId: conversationId,
          pageSize: 20,
          cursor: null,
        ),
      );

      if (!mounted) return;

      // 2b. Retry mechanism for new conversations (server may not be ready yet)
      // Newly created business/support conversations may have no messages on the
      // first fetch because the server-side initialization (welcome message, etc.)
      // hasn't completed yet. We retry with a delay to give the server time.
      if (response.list.isEmpty &&
          localMaxSeqId == 0 &&
          _syncRetryCount < _maxSyncRetries) {
        _syncRetryCount++;
        debugPrint(
          "[Sync] New conversation, empty response from server. "
          "Retry $_syncRetryCount of $_maxSyncRetries in 2s...",
        );
        if (mounted) state = state.copyWith(isInitializing: false);
        await Future.delayed(const Duration(seconds: 2));
        if (!mounted) return;
        return performIncrementalSync();
      }

      // Reset retry counter on success
      _syncRetryCount = 0;

      if (response.list.isNotEmpty) {
        final firstMsg = response.list.first;
        final int serverMaxSeqId = (firstMsg.seqId ?? 0);

        // 3. Decision: Does a gap exist between local and server sequence IDs?
        if (localMaxSeqId > 0 && serverMaxSeqId > localMaxSeqId) {
          debugPrint(
            "[Sync] Gap detected: Local $localMaxSeqId, Server $serverMaxSeqId",
          );

          final lastMsg = response.list.last;
          final int oldestInThisPage = (lastMsg.seqId ?? 0);

          if (oldestInThisPage <= localMaxSeqId) {
            // Scenario A-1: Gap bridged within the current page
            await _saveApiMessages(response.list);
          } else {
            // Scenario A-2: Large gap detected; trigger recursive back-fill
            debugPrint(
              "[Sync] Large gap detected; initiating recursive bridge...",
            );
            await _recursiveSyncGap(localMaxSeqId, oldestInThisPage);
            await _saveApiMessages(response.list);
          }
        } else {
          // Scenario B: No gap or fresh database
          await _saveApiMessages(response.list);
        }

        // 4. Invalidate conversation list so the new conversation appears immediately
        // when the user navigates back to the conversation list page.
        // This handles the case where CustomerServiceHelper.startChat() creates a
        // new business/support conversation but doesn't have ref access to invalidate.
        try {
          ref.invalidate(conversationListProvider);
        } catch (_) {
          // Safeguard: invalidation failures are non-critical
        }
      }

      if (response.list.length < 20) {
        state = state.copyWith(hasMore: false);
      }

      // =====================================================
      // Cold Boot State Self-Healing
      // =====================================================
      try {
        // A. Compare remote unread count with local status
        final remoteConv = await Api.chatDetailApi(conversationId);
        final localConv = await _repo.getConversation(conversationId);
        final int localUnread = localConv?.unreadCount ?? 0;

        // B. Resolution: If server says 0 but local says > 0, force local reset
        if (remoteConv.unreadCount == 0 && localUnread > 0) {
          debugPrint(
            "[Sync] State mismatch detected; performing silent healing...",
          );

          int targetReadSeqId = localMaxSeqId;
          if (response.list.isNotEmpty) {
            final firstMsg = response.list.first;
            final int serverTopSeq = (firstMsg.seqId ?? 0);
            if (serverTopSeq > targetReadSeqId) {
              targetReadSeqId = serverTopSeq;
            }
          }

          // Force local read status synchronization
          await _repo.markAsReadLocally(conversationId, targetReadSeqId);
          await _repo.forceClearUnread(conversationId);

          debugPrint("[Sync] Red dot state synchronized.");
        }
      } catch (e) {
        debugPrint("[Sync] Self-healing check failed: $e");
      }
    } catch (e) {
      debugPrint("[Sync] Incremental sync failed: $e");
    } finally {
      if (mounted) state = state.copyWith(isInitializing: false);
    }
  }

  /// Recursively fetches historical messages until the target SeqId is reached
  Future<void> _recursiveSyncGap(int targetSeqId, int currentCursor) async {
    debugPrint("[Sync] Stitching gap before cursor: $currentCursor");
    try {
      final response = await Api.chatMessagesApi(
        MessageHistoryRequest(
          conversationId: conversationId,
          pageSize: 50,
          cursor: currentCursor,
        ),
      );

      if (response.list.isEmpty) return;

      await _saveApiMessages(response.list);

      final lastMsg = response.list.last;
      final int oldestSeq = (lastMsg.seqId ?? 0);

      if (oldestSeq > targetSeqId) {
        await _recursiveSyncGap(targetSeqId, oldestSeq);
      } else {
        debugPrint("[Sync] Gap bridged successfully.");
      }
    } catch (e) {
      debugPrint("[Sync] Recursive sync failed: $e");
    }
  }

  /// Internal utility: Maps and persists API messages to local storage
  Future<void> _saveApiMessages(List<dynamic> apiMsgs) async {
    final currentUserId = ref.read(userProvider)?.id;
    final uiMsgs = apiMsgs
        .map(
          (m) =>
              ChatUiModelMapper.fromApiModel(m, conversationId, currentUserId),
        )
        .toList();

    // Architectural Defense: Uses saveBatch to prevent overwriting local HD images
    // with server-provided empty thumbnail paths.
    await _repo.saveBatch(uiMsgs);
  }

  // ============================================================
  // Pull-to-Load History
  // ============================================================

  Future<void> loadMore() async {
    if (state.messages.length < 20) {
      state = state.copyWith(hasMore: false);
      return;
    }

    if (state.isLoadingMore || !state.hasMore) return;

    state = state.copyWith(isLoadingMore: true);

    _currentLimit += 50;
    _subscribeToStream();

    await Future.delayed(const Duration(milliseconds: 100));
    final newLength = state.messages.length;

    if (newLength < _currentLimit) {
      await _fetchHistoryFromApi();
    } else {
      state = state.copyWith(isLoadingMore: false);
    }
  }

  Future<void> _fetchHistoryFromApi() async {
    try {
      if (state.messages.isEmpty) {
        state = state.copyWith(isLoadingMore: false);
        return;
      }

      final oldestMsg = state.messages.last;
      final cursor = oldestMsg.seqId;

      if (cursor == null) {
        state = state.copyWith(isLoadingMore: false);
        return;
      }

      final response = await Api.chatMessagesApi(
        MessageHistoryRequest(
          conversationId: conversationId,
          pageSize: 50,
          cursor: cursor,
        ),
      );

      if (response.list.isEmpty) {
        state = state.copyWith(hasMore: false, isLoadingMore: false);
      } else {
        await _saveApiMessages(response.list);
        if (response.list.length < 50) {
          state = state.copyWith(hasMore: false, isLoadingMore: false);
        } else {
          state = state.copyWith(isLoadingMore: false);
        }
      }
    } catch (e) {
      debugPrint("[ChatViewModel] Fetch history failed: $e");
      state = state.copyWith(isLoadingMore: false);
    }
  }

  // ============================================================
  // AI Streaming State (Socket ai_token / ai_done)
  // ============================================================

  /// Update AI streaming token (called by ChatEventHandler._onAiEvent)
  void updateAiToken(String token) {
    if (!mounted) return;
    state = state.copyWith(
      currentAiToken: state.currentAiToken + token,
      isAiStreaming: true,
    );
  }

  /// Update AI status text (called by ChatEventHandler._onAiEvent for step events)
  void updateAiStatusText(String text) {
    if (!mounted) return;
    state = state.copyWith(aiStatusText: text, isAiStreaming: true);
  }

  /// Clear AI streaming state (called by ChatEventHandler on ai_done)
  void clearAiStreaming() {
    if (!mounted) return;
    state = state.copyWith(
      isAiStreaming: false,
      currentAiToken: '',
      aiStatusText: '',
    );
  }

  void setConfirm(AiConfirmData data) {
    // 卡片轮次没有流式正文：清掉「正在输入」气泡，避免卡片下方留一个闪烁光标。
    state = state.copyWith(
      confirmData: data,
      confirmCardStatus: ConfirmCardStatus.pending,
      isAiStreaming: false,
      currentAiToken: '',
      aiStatusText: '',
      confirmOtpExpiresAt: 0,
      clearAiError: true,
    );
  }

  /// 应用服务端拉取到的未完成动作（socket 事件丢失 / 重进会话后的补偿）。
  ///
  /// 去重规则：当前已有一张「活卡」（可点击、确认中、输码中）时一律保留，
  /// 不覆盖——恢复是尽力而为，不能顶掉用户正在操作的卡片。只有卡片已过期/
  /// 失败/取消，或当前根本没有卡片时才应用恢复结果。
  void applyRecoveredPending(AiPendingConfirm pending) {
    if (!mounted) return;
    if (state.confirmData != null &&
        _isConfirmActive(state.confirmCardStatus)) {
      return;
    }

    // CONFIRMED：提现已确认、正在等短信验证码，直接进入输码态。
    if (pending.awaitingOtp) {
      state = state.copyWith(
        confirmData: pending.card,
        confirmCardStatus: ConfirmCardStatus.awaitingOtp,
        confirmOtpExpiresAt: pending.otpExpiresAt,
        isAiStreaming: false,
        currentAiToken: '',
        aiStatusText: '',
        clearAiError: true,
      );
      return;
    }

    // CONFIRM_CREATED：服务端已重签令牌，按普通待确认卡展示。
    state = state.copyWith(
      confirmData: pending.card,
      confirmCardStatus: ConfirmCardStatus.pending,
      confirmOtpExpiresAt: 0,
      isAiStreaming: false,
      currentAiToken: '',
      aiStatusText: '',
      clearAiError: true,
    );
  }

  /// 卡片是否仍在进行中（用户尚未得到终态）。
  bool _isConfirmActive(ConfirmCardStatus status) =>
      status == ConfirmCardStatus.pending ||
      status == ConfirmCardStatus.loading ||
      status == ConfirmCardStatus.awaitingOtp ||
      status == ConfirmCardStatus.otpSubmitting;

  /// 从服务端拉取本会话未完成的确认动作并应用。
  ///
  /// 恢复是尽力而为：网络或服务端失败只记日志，不能让聊天主流程受影响。
  Future<void> recoverPendingCard() async {
    if (!mounted) return;
    try {
      final pending = await _gateway.recoverPending(conversationId);
      if (!mounted || pending == null) return;
      applyRecoveredPending(pending);
    } catch (e) {
      debugPrint('[ChatViewModel] recover pending card failed: $e');
    }
  }

  /// 通过一次性令牌确认动作。提现动作会返回 needOtp，进入验证码输入态。
  Future<void> confirmAction() async {
    final confirm = state.confirmData;
    if (confirm == null) return;
    if (confirm.confirmToken.isEmpty) return;
    if (state.confirmCardStatus == ConfirmCardStatus.expired ||
        state.confirmCardStatus == ConfirmCardStatus.loading) {
      return;
    }

    state = state.copyWith(
      confirmCardStatus: ConfirmCardStatus.loading,
      clearAiError: true,
    );

    try {
      final response = await _gateway.confirm(confirm.confirmToken);
      if (!mounted) return;

      if (response.needOtp) {
        state = state.copyWith(
          confirmCardStatus: ConfirmCardStatus.awaitingOtp,
          confirmOtpExpiresAt: response.otpExpiresAt,
        );
        return;
      }

      if (!response.success) {
        state = state.copyWith(
          confirmCardStatus: _isConfirmTokenTerminal(response.message)
              ? ConfirmCardStatus.expired
              : ConfirmCardStatus.failed,
          confirmErrorMessage: response.message ?? '操作失败',
        );
        return;
      }

      state = state.copyWith(
        confirmCardStatus: ConfirmCardStatus.success,
        clearConfirm: true,
      );
    } catch (e) {
      if (!mounted) return;
      final text = _errorText(e);
      state = state.copyWith(
        confirmCardStatus: _isConfirmTokenTerminal(text)
            ? ConfirmCardStatus.expired
            : ConfirmCardStatus.failed,
        confirmErrorMessage: text,
      );
    }
  }

  /// 提交短信验证码。验证失败时保留输入（状态维持 awaitingOtp）。
  Future<void> submitConfirmOtp(String code) async {
    final confirm = state.confirmData;
    if (confirm == null) return;
    if (state.confirmCardStatus != ConfirmCardStatus.awaitingOtp) return;
    if (_otpSubmitting) return;

    _otpSubmitting = true;
    state = state.copyWith(
      confirmCardStatus: ConfirmCardStatus.otpSubmitting,
      clearAiError: true,
    );
    try {
      final response = await _gateway.confirmWithOtp(code);
      if (!mounted) return;

      if (response.needOtp || !response.success) {
        state = state.copyWith(
          confirmCardStatus: ConfirmCardStatus.awaitingOtp,
          confirmErrorMessage: response.message ?? '验证码错误，请重试',
        );
        return;
      }

      state = state.copyWith(
        confirmCardStatus: ConfirmCardStatus.success,
        clearConfirm: true,
      );
    } catch (e) {
      if (!mounted) return;
      // 保留卡片与已输入内容，允许在有效期内重试。
      state = state.copyWith(
        confirmCardStatus: ConfirmCardStatus.awaitingOtp,
        confirmErrorMessage: _errorText(e),
      );
    } finally {
      _otpSubmitting = false;
    }
  }

  /// 取消动作：本地立即关闭卡片，服务端取消为尽力而为（失败也关闭）。
  ///
  /// 恢复出的待输码卡没有令牌（`CONFIRM_CREATED` 的令牌已随首次确认消费），
  /// 必须靠 `requestId` 绑定到对应的待执行任务，服务端才敢撤销。
  Future<void> cancelConfirm() async {
    final confirm = state.confirmData;
    final token = confirm?.confirmToken ?? '';
    final requestId = confirm?.requestId;
    if (!mounted) return;
    if (token.isEmpty && (requestId == null || requestId.isEmpty)) {
      clearConfirm();
      return;
    }

    state = state.copyWith(
      confirmCardStatus: ConfirmCardStatus.cancelled,
      clearConfirm: true,
      clearAiError: true,
    );

    try {
      await _gateway.cancel(token, requestId: requestId);
    } catch (_) {
      // 本地已经关闭，网络失败不影响用户。
    }
  }

  /// 卡片到期：禁用确认/取消并展示已过期。
  void markConfirmExpired() {
    if (!mounted) return;
    if (state.confirmData == null) return;
    state = state.copyWith(confirmCardStatus: ConfirmCardStatus.expired);
  }

  /// 处理服务端 AI_ACTION_RESULT：成功关闭卡片，失败展示可读原因并允许重试。
  void handleActionResult(AiActionResult result) {
    if (!mounted) return;

    final confirm = state.confirmData;
    if (confirm != null &&
        confirm.action.isNotEmpty &&
        result.action.isNotEmpty &&
        confirm.action != result.action) {
      // 不是当前卡片对应的动作，忽略。
      return;
    }

    if (result.success) {
      state = state.copyWith(
        confirmCardStatus: ConfirmCardStatus.success,
        clearConfirm: true,
      );
    } else {
      state = state.copyWith(
        confirmCardStatus: ConfirmCardStatus.failed,
        confirmErrorMessage: result.message.isNotEmpty ? result.message : '操作失败',
      );
    }
  }

  /// 重新发送提现验证码；失败保留卡片和错误提示。
  Future<void> resendConfirmOtp() async {
    if (state.confirmCardStatus != ConfirmCardStatus.awaitingOtp &&
        state.confirmCardStatus != ConfirmCardStatus.otpSubmitting) {
      return;
    }
    if (_otpSubmitting) return;
    try {
      final response = await _gateway.resendOtp();
      if (!mounted) return;
      state = state.copyWith(
        confirmCardStatus: ConfirmCardStatus.awaitingOtp,
        confirmOtpExpiresAt: response.otpExpiresAt,
        clearAiError: true,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        confirmCardStatus: ConfirmCardStatus.awaitingOtp,
        confirmErrorMessage: _errorText(e),
      );
    }
  }

  /// 用户开始修改输入时清掉旧错误，避免红色提示一直挂着。
  void clearConfirmError() {
    if (!mounted) return;
    if (state.confirmErrorMessage == null) return;
    state = state.copyWith(clearAiError: true);
  }

  /// 人工交接状态横幅（转人工/离线/回 AI）。
  void setHandoffBanner(String? text) {
    if (!mounted) return;
    state = state.copyWith(handoffBanner: text ?? '');
    if (text == null) {
      state = state.copyWith(clearHandoffBanner: true);
    }
  }

  void clearConfirm() {
    if (!mounted) return;
    state = state.copyWith(
      confirmCardStatus: ConfirmCardStatus.pending,
      clearConfirm: true,
      clearAiError: true,
    );
  }

  String _errorText(Object error) {
    if (error is AiActionException) return error.message;
    return error.toString();
  }

  /// 确认令牌失效/过期是终态错误：再点只会得到同一个 400，
  /// 应把卡片置为 expired（按钮禁用），而不是可重试的 failed。
  bool _isConfirmTokenTerminal(String? message) {
    final text = (message ?? '').toLowerCase();
    return text.contains('confirm token') &&
        (text.contains('invalid') || text.contains('expired'));
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

/// Provider definition with Ref injection for repository access
final chatViewModelProvider = StateNotifierProvider.family
    .autoDispose<ChatViewModel, ChatListState, String>((ref, conversationId) {
      return ChatViewModel(conversationId, ref);
    });
