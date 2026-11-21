part of 'chat_page.dart';

// --- Component: Announcement Bar ---
class ChatAnnouncementBar extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;

  const ChatAnnouncementBar({super.key, required this.text, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.bgSecondary,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 10.h),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: context.borderPrimary, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.campaign,
                color: context.textBrandPrimary900,
                size: 20.sp,
              ),
              SizedBox(width: 10.w),
              Expanded(
                child: Text(
                  text.replaceAll('\n', ' '),
                  style: TextStyle(
                    fontSize: 13.sp,
                    color: context.textPrimary900,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(width: 8.w),
              Icon(
                Icons.arrow_forward_ios,
                size: 12.sp,
                color: context.textSecondary700,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// --- Helper: AppBar Construction Method ---
PreferredSizeWidget _buildAppBar(
  BuildContext context,
  ConversationDetail? detail,
  bool isGroup,
  WidgetRef ref, {
  required String conversationId,
  VoidCallback? onSettingsTap,
  bool isSyncing = false, // <-- Added syncing flag for header loader
}) {
  // 1. Retrieve current user ID
  final myUserId = ref.read(userProvider)?.id;

  // 2. Fetch TargetId directly using the Model method
  // Safe to call even if detail is null
  final targetUserId = detail?.getTargetId(myUserId);

  // 3. Title and Avatar configuration
  final displayName = detail?.getDisplayName(myUserId) ?? "Chat";
  final displayAvatar = detail?.getDisplayAvatar(myUserId);

  return AppBar(
    backgroundColor: context.bgPrimary,
    surfaceTintColor: Colors.transparent,
    elevation: 0.5,
    shadowColor: Colors.black.withOpacity(0.1),
    titleSpacing: 0,
    leadingWidth: 40,
    leading: IconButton(
      icon: Icon(
        Icons.arrow_back_ios_new,
        color: context.textPrimary900,
        size: 22.sp,
      ),
      onPressed: () =>
          context.canPop() ? context.pop() : context.go('/conversations'),
    ),
    title: Row(
      children: [
        CircleAvatar(
          radius: 18.r,
          backgroundColor: Colors.grey[200],
          backgroundImage: detail?.avatar != null
              ? CachedNetworkImageProvider(
                  UrlResolver.resolveImage(
                    context,
                    displayAvatar,
                    logicalWidth: 36,
                  ),
                )
              : null,
          child: detail?.avatar == null
              ? Icon(Icons.person, color: context.textSecondary700, size: 20.sp)
              : null,
        ),
        SizedBox(width: 10.w),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  displayName,
                  style: TextStyle(
                    fontSize: 17.sp,
                    fontWeight: FontWeight.w600,
                    color: context.textPrimary900,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // Silent Header Loader (WeChat/Telegram style)
              if (isSyncing) ...[
                SizedBox(width: 8.w),
                SizedBox(
                  width: 14.r,
                  height: 14.r,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.textSecondary700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
    actions: [
      // Call buttons are hidden for group chats and customer-service
      // conversations (type SUPPORT or BUSINESS) — neither supports calls.
      if (!isGroup &&
          detail?.type != ConversationType.support &&
          detail?.type != ConversationType.business) ...[
        // 1. Video Call Button
        IconButton(
          icon: Icon(
            Icons.videocam,
            color: context.textPrimary900,
            size: 24.sp,
          ),
          onPressed: () {
            if (targetUserId == null) {
              // Target user not found
              return;
            }
            // Resolve full avatar URL to ensure CallPage renders correctly
            final avatarUrl = detail?.avatar != null
                ? UrlResolver.resolveImage(context, displayAvatar)
                : null;

            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => CallPage(
                  targetId: targetUserId,
                  targetName: displayName,
                  targetAvatar: avatarUrl,
                  isVideo: true, // Enable camera
                ),
              ),
            );
          },
        ),

        // 2. Voice Call Button
        IconButton(
          icon: Icon(Icons.call, color: context.textPrimary900, size: 22.sp),
          onPressed: () {
            if (targetUserId == null) return;

            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => CallPage(
                  targetId: targetUserId,
                  targetName: displayName,
                  targetAvatar: displayAvatar,
                  isVideo: false, // Voice-only mode
                ),
              ),
            );
          },
        ),
      ],

      // 3. Refresh / Re-Sync Button (shown when not actively syncing)
      if (!isSyncing)
        IconButton(
          icon: Icon(Icons.refresh, color: context.textPrimary900, size: 22.sp),
          tooltip: 'Refresh',
          onPressed: () {
            // Read the ViewModel notifier and trigger incremental sync
            final notifier = ref.read(
              chatViewModelProvider(conversationId).notifier,
            );
            notifier.performIncrementalSync();
          },
        ),

      // 4. More Actions (Profile/Settings)
      IconButton(
        icon: Icon(
          Icons.more_horiz,
          color: context.textPrimary900,
          size: 24.sp,
        ),
        onPressed: onSettingsTap, // Handled by logic layer
      ),
      SizedBox(width: 8.w),
    ],
  );
}

/// 流式打字机气泡 — 显示 AI 逐字回复
Widget _buildStreamingBubble(BuildContext context, ChatListState chatState) {
  final hasContent = chatState.currentAiToken.isNotEmpty;
  return Container(
    margin: EdgeInsets.symmetric(vertical: 4, horizontal: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Avatar slot (内置图标，不加载网络图片)
        Container(
          width: 40.w,
          height: 40.w,
          margin: EdgeInsets.only(right: 8.w),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6.r),
            color: const Color(0xFFF5F5F5),
          ),
          child: Icon(Icons.support_agent, color: const Color(0xFF9E9E9E), size: 24.sp),
        ),
        // Bubble content
        Flexible(
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 8.h),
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
                // Step indicator text (e.g. "Thinking...", tool name)
                if (chatState.aiStatusText.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(bottom: 4.h),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 6),
                        Text(
                          chatState.aiStatusText,
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey[500],
                          ),
                        ),
                      ],
                    ),
                  ),
                // Streaming token text
                if (hasContent) ...[
                  Text(
                    chatState.currentAiToken,
                    style: TextStyle(
                      fontSize: 16.sp,
                      color: Colors.black87,
                      height: 1.4,
                    ),
                  ),
                  SizedBox(height: 2),
                ],
                // Blinking cursor (shows even when content is empty, for waiting state)
                _BlinkingCursor(),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// 闪烁光标组件（打字机效果的视觉提示）
class _BlinkingCursor extends StatefulWidget {
  @override
  State<_BlinkingCursor> createState() => _BlinkingCursorState();
}

class _BlinkingCursorState extends State<_BlinkingCursor>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _controller,
      child: Container(
        width: 2,
        height: 16,
        decoration: BoxDecoration(
          color: context.textBrandPrimary900,
          borderRadius: BorderRadius.circular(1),
        ),
      ),
    );
  }
}

// --- Component: AI Confirm Card ---
Widget _buildConfirmCard(
  BuildContext context,
  ChatListState chatState, {
  required String conversationId,
  required VoidCallback onCancelConfirm,
  required VoidCallback onConfirmAction,
  required ValueChanged<String> onSubmitOtp,
  required VoidCallback onExpired,
  required VoidCallback onResendOtp,
  required VoidCallback onOtpChanged,
}) {
  final confirm = chatState.confirmData;
  if (confirm == null) return const SizedBox.shrink();
  return AiConfirmCard(
    key: ValueKey('confirm_${confirm.confirmToken}'),
    data: confirm,
    status: chatState.confirmCardStatus,
    errorMessage: chatState.confirmErrorMessage,
    onConfirm: onConfirmAction,
    onCancel: onCancelConfirm,
    onSubmitOtp: onSubmitOtp,
    onExpired: onExpired,
    onResendOtp: onResendOtp,
    onOtpChanged: onOtpChanged,
    otpExpiresAt: chatState.confirmOtpExpiresAt,
  );
}

// --- Component: Bottom Loading Indicator ---
Widget _buildLoadingIndicator(BuildContext context, bool hasMore) {
  if (hasMore) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 15),
      alignment: Alignment.center,
      child: SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: context.textBrandPrimary900,
        ),
      ),
    );
  } else {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 15),
      alignment: Alignment.center,
      child: Text(
        "—— No more history ——",
        style: TextStyle(color: Colors.grey[400], fontSize: 12),
      ),
    );
  }
}
