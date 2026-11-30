import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/core/store/user_store.dart';
import 'package:flutter_app/ui/modal/dialog/radix_modal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import 'package:flutter_app/app/routes/app_router.dart';
import 'package:flutter_app/common.dart';
import 'package:flutter_app/core/providers/socket_provider.dart';
import 'package:flutter_app/core/services/customer_service/customer_service_helper.dart';
import 'package:flutter_app/components/preloader/scroll_aware_preloader.dart';
import 'package:flutter_app/ui/chat/components/chat_action_sheet.dart';
import 'package:flutter_app/ui/chat/providers/chat_group_provider.dart';
import 'package:flutter_app/ui/chat/providers/chat_room_provider.dart';
import 'package:flutter_app/ui/chat/providers/chat_view_model.dart';
import 'package:flutter_app/ui/chat/providers/conversation_provider.dart';
import 'package:flutter_app/ui/chat/services/chat_action_service.dart';
import 'package:flutter_app/ui/chat/services/media/location_service.dart';
import 'package:flutter_app/utils/media/url_resolver.dart';
import '../../toast/radix_toast.dart';
import '../call/call_page.dart';
import '../components/chat_bubble.dart';
import '../components/chat_input/modern_chat_input_bar.dart';
import '../models/ai_action_model.dart';
import '../components/bubbles/ai_confirm_card.dart';
import '../models/chat_ui_model.dart';
import '../models/conversation.dart';
import '../models/selection_types.dart';

// Logic and Widget parts declaration
part 'chat_page_logic.dart';
part 'chat_page_widgets.dart';

class ChatPage extends ConsumerStatefulWidget {
  final String conversationId;
  final String title;

  const ChatPage({
    super.key,
    required this.conversationId,
    this.title = 'Group Chat',
  });

  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage> with ChatPageLogic {
  @override
  void initState() {
    super.initState();
    initLogic();
  }

  @override
  void dispose() {
    disposeLogic();
    try {
      ref.read(activeConversationIdProvider.notifier).state = null;
    } catch (_) {}
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // ── SUPPORT/AI 对话统一使用 ChatViewModel + Socket AI events ──
    ref.watch(chatControllerProvider(widget.conversationId));

    // Synchronize the active conversation ID for signaling or notification filtering
    Future.microtask(() {
      if (mounted)
        ref.read(activeConversationIdProvider.notifier).state =
            widget.conversationId;
    });

    // Conversation detail for determining type and permissions
    final detail =
        ref.watch(chatGroupProvider(widget.conversationId)).valueOrNull ??
        ref.watch(chatDetailProvider(widget.conversationId)).valueOrNull;

    // Data Source and View Models
    final chatState = ref.watch(chatViewModelProvider(widget.conversationId));
    final messages = chatState.messages;
    final actionService = ref.read(
      chatActionServiceProvider(widget.conversationId),
    );

    final bool isGroup = detail?.type == ConversationType.group;

    // Permission and Restriction Check
    final permission = checkPermission(detail, isGroup);
    final bool canSend = permission.canSend;
    final String disableReason = permission.reason;

    // Announcement Handling
    final announcement = detail?.announcement;
    final hasAnnouncement =
        announcement != null && announcement.trim().isNotEmpty;

    return WillPopScope(
      onWillPop: onWillPop,
      child: Scaffold(
        backgroundColor: context.bgPrimary,
        resizeToAvoidBottomInset: true,
        // Pass the isSyncing state and settings callback to the AppBar
        appBar: _buildAppBar(
          context,
          detail,
          isGroup,
          ref,
          conversationId: widget.conversationId,
          // Show AppBar spinner whenever syncing, even when messages are visible.
          // This is WeChat/Telegram style: content shows instantly, spinner signals background sync.
          isSyncing: chatState.isInitializing,
          onSettingsTap: () {
            if (detail != null) {
              goToSettingsAndHandleSearch(detail, isGroup);
            }
          },
        ),
        body: Column(
          children: [
            // Announcement Bar (Group chats only)
            if (hasAnnouncement && isGroup)
              ChatAnnouncementBar(
                text: announcement,
                onTap: () => showAnnouncementDialog(context, announcement),
              ),

            // Message List Area
            Expanded(
              child: Builder(
                builder: (context) {
                  // Empty state: Show only when no messages AND not streaming AND not initializing
                  if (messages.isEmpty &&
                      !chatState.isAiStreaming &&
                      !chatState.isInitializing) {
                    return Center(
                      child: GestureDetector(
                        onTap: () {
                          final notifier = ref.read(
                            chatViewModelProvider(
                              widget.conversationId,
                            ).notifier,
                          );
                          notifier.performIncrementalSync();
                        },
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.inbox_outlined,
                              size: 48,
                              color: Colors.grey[400],
                            ),
                            SizedBox(height: 12),
                            Text(
                              "No messages yet",
                              style: TextStyle(
                                color: Colors.grey[400],
                                fontSize: 15,
                              ),
                            ),
                            SizedBox(height: 8),
                            Text(
                              "Tap to retry",
                              style: TextStyle(
                                color: Colors.grey[500],
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  final bool hasStreamingBubble = chatState.isAiStreaming;
                  // 流式气泡在 index 0（reverse: true 最底部），其后是消息列表 + loading
                  final int itemCount = messages.length + 1 +
                      (hasStreamingBubble ? 1 : 0);

                  return Stack(
                    children: [
                      if (chatState.handoffBanner?.isNotEmpty == true)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: SafeArea(
                            bottom: false,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              color: Theme.of(context)
                                  .colorScheme
                                  .secondaryContainer,
                              child: Text(
                                chatState.handoffBanner!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSecondaryContainer,
                                ),
                              ),
                            ),
                          ),
                        ),
                      GestureDetector(
                        onTap: () {
                          FocusScope.of(context).unfocus();
                          closePanel();
                        },
                        child: ScrollAwarePreloader(
                          items: messages,
                          itemAverageHeight: 300.0,
                          preloadWindow: 30,
                          predictWidth: 240.0,
                          child: ScrollablePositionedList.builder(
                            itemScrollController: itemScrollController,
                            itemPositionsListener: itemPositionsListener,
                            reverse: true,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            itemCount: itemCount,
                            itemBuilder: (context, index) {
                              // 流式气泡：始终在 index 0（reverse: true 的最底部 = 最新位置）
                              // 确认卡片优先级高于流式气泡
                              if (chatState.confirmData != null && index == 0) {
                                return _buildConfirmCard(
                                  context, chatState,
                                  conversationId: widget.conversationId,
                                  onCancelConfirm: () => ref.read(chatViewModelProvider(widget.conversationId).notifier).cancelConfirm(),
                                  onConfirmAction: () => ref.read(chatViewModelProvider(widget.conversationId).notifier).confirmAction(),
                                  onSubmitOtp: (code) => ref.read(chatViewModelProvider(widget.conversationId).notifier).submitConfirmOtp(code),
                                  onExpired: () => ref.read(chatViewModelProvider(widget.conversationId).notifier).markConfirmExpired(),
                                  onResendOtp: () => ref.read(chatViewModelProvider(widget.conversationId).notifier).resendConfirmOtp(),
                                  onOtpChanged: () => ref.read(chatViewModelProvider(widget.conversationId).notifier).clearConfirmError(),
                                );
                              }
                              if (hasStreamingBubble) {
                                if (index == 0) {
                                  return _buildStreamingBubble(
                                    context,
                                    chatState,
                                  );
                                }
                                // 有气泡时，后续索引 +1
                                final msgIndex = index - 1;
                                if (msgIndex == messages.length) {
                                  return _buildLoadingIndicator(
                                    context,
                                    chatState.hasMore,
                                  );
                                }
                                final msg = messages[msgIndex];
                                return ChatBubble(
                                  key: ValueKey(msg.id),
                                  isGroup: isGroup,
                                  message: msg,
                                  showReadStatus:
                                      msg.isMe &&
                                      msg.status == MessageStatus.read &&
                                      msgIndex == 0,
                                  onRetry: () => actionService.resend(msg.id),
                                  onLongPress: (m) =>
                                      onMessageLongPress(context, m),
                                );
                              } else {
                                // 无流式气泡：原始逻辑
                                if (index == messages.length) {
                                  return _buildLoadingIndicator(
                                    context,
                                    chatState.hasMore,
                                  );
                                }
                                final msg = messages[index];
                                return ChatBubble(
                                  key: ValueKey(msg.id),
                                  isGroup: isGroup,
                                  message: msg,
                                  showReadStatus:
                                      msg.isMe &&
                                      msg.status == MessageStatus.read &&
                                      index == 0,
                                  onRetry: () => actionService.resend(msg.id),
                                  onLongPress: (m) =>
                                      onMessageLongPress(context, m),
                                );
                              }
                            },
                          ),
                        ),
                      ),

                      // Scroll-to-bottom FAB (visible when not at bottom)
                      if (!isAtBottom)
                        Positioned(
                          right: 8.w,
                          bottom: 8.h,
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 200),
                            opacity: isAtBottom ? 0.0 : 1.0,
                            child: FloatingActionButton.small(
                              heroTag: 'scroll_to_bottom',
                              backgroundColor: context.bgPrimary,
                              elevation: 3,
                              onPressed: scrollToBottom,
                              child: Icon(
                                Icons.arrow_downward,
                                color: context.textBrandPrimary900,
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),

            // Input Section
            if (canSend)
              ModernChatInputBar(
                conversationId: widget.conversationId,
                onSend: (text) => handleSendText(text),
                onSendVoice: actionService.sendVoiceMessage,
                onSendImage: (file) => actionService.sendImage(file),
                onSendVideo: (file) => actionService.sendVideo(file),
                onAddPressed: togglePanel,
                onTextFieldTap: closePanel,
              )
            else
              // Disabled Input State (Muted or Group Restriction)
              Container(
                width: double.infinity,
                padding: EdgeInsets.symmetric(vertical: 16.h),
                color: context.bgSecondary,
                alignment: Alignment.center,
                child: Text(
                  disableReason,
                  style: TextStyle(color: context.textSecondary700),
                ),
              ),

            // Functional Bottom Panel (Action Grid)
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutQuad,
              height: isPanelOpen
                  ? 280.h + MediaQuery.of(context).padding.bottom
                  : 0,
              color: context.bgPrimary,
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: ChatActionSheet(
                  type: ActionSheetType.grid,
                  actions: [
                    ActionItem(
                      label: "Photos",
                      icon: Icons.photo_library,
                      onTap: handlePickImage,
                    ),
                    ActionItem(
                      label: "Camera",
                      icon: Icons.camera_alt,
                      onTap: handleTakePhoto,
                    ),
                    ActionItem(
                      label: "Video",
                      icon: Icons.videocam,
                      onTap: handlePickVideo,
                    ),
                    ActionItem(
                      label: "File",
                      icon: Icons.folder,
                      onTap: handleTakeFile,
                    ),
                    ActionItem(
                      label: "Location",
                      icon: Icons.location_on,
                      onTap: handleTakeLocation,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
