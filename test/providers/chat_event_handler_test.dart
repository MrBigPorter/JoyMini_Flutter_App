import 'package:flutter_app/core/constants/socket_events.dart';
import 'package:flutter_app/core/services/socket/socket_service.dart';
import 'package:flutter_app/ui/chat/handlers/chat_event_handler.dart';
import 'package:flutter_app/ui/chat/models/ai_action_model.dart';
import 'package:flutter_app/ui/chat/providers/chat_view_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingChatViewModel extends ChatViewModel {
  _RecordingChatViewModel(String conversationId, Ref ref)
    : super(conversationId, ref, autoInit: false);

  int syncCount = 0;
  int recoverCount = 0;
  final List<String> tokens = [];
  final List<AiConfirmData> confirms = [];

  @override
  Future<void> performIncrementalSync() async {
    syncCount += 1;
  }

  @override
  void updateAiToken(String token) {
    if (token.isNotEmpty) tokens.add(token);
  }

  @override
  Future<void> recoverPendingCard() async {
    recoverCount += 1;
  }

  @override
  void setConfirm(AiConfirmData data) {
    confirms.add(data);
    super.setConfirm(data);
  }
}

final _refProvider = Provider<Ref>((ref) => ref);

void main() {
  late SocketService socket;
  late ProviderContainer container;
  late Map<String, _RecordingChatViewModel> viewModels;

  setUp(() {
    socket = SocketService();
    viewModels = {};
    container = ProviderContainer(
      overrides: [
        chatViewModelProvider.overrideWith((ref, conversationId) {
          return viewModels.putIfAbsent(
            conversationId,
            () => _RecordingChatViewModel(conversationId, ref),
          );
        }),
      ],
    );
    addTearDown(container.dispose);

    // autoDispose family: keep the view-model providers alive for the test.
    final subscriptions = [
      for (final id in ['conv-a', 'conv-b'])
        container.listen(chatViewModelProvider(id), (_, _) {}),
    ];
    addTearDown(() {
      for (final subscription in subscriptions) {
        subscription.close();
      }
    });
  });

  group('ChatEventHandler reconnect lifecycle', () {
    test('every onConnected event rejoins and triggers incremental sync', () async {
      final handler = ChatEventHandler(
        'conv-a',
        container.read(_refProvider),
        socket,
        'me',
      )..initForTest();
      addTearDown(handler.dispose);

      socket.triggerConnectedForTest();
      await pumpEventQueue();
      socket.triggerConnectedForTest();
      await pumpEventQueue();

      expect(viewModels['conv-a']?.syncCount, 2);
    });

    test('disposing one handler keeps other handlers subscribed', () async {
      final ref = container.read(_refProvider);
      final handlerA = ChatEventHandler('conv-a', ref, socket, 'me')
        ..initForTest();
      final handlerB = ChatEventHandler('conv-b', ref, socket, 'me')
        ..initForTest();
      addTearDown(handlerA.dispose);
      addTearDown(handlerB.dispose);

      handlerA.dispose();

      socket.triggerConnectedForTest();
      await pumpEventQueue();

      expect(viewModels['conv-a']?.syncCount ?? 0, 0);
      expect(viewModels['conv-b']?.syncCount, 1);
    });
  });

  group('ChatEventHandler confirm recovery', () {
    test('init pulls the pending card once', () async {
      final handler = ChatEventHandler(
        'conv-a',
        container.read(_refProvider),
        socket,
        'me',
      )..initForTest();
      addTearDown(handler.dispose);

      await pumpEventQueue();

      expect(viewModels['conv-a']?.recoverCount, 1);
    });

    test('each reconnect pulls the pending card once', () async {
      final handler = ChatEventHandler(
        'conv-a',
        container.read(_refProvider),
        socket,
        'me',
      )..initForTest();
      addTearDown(handler.dispose);

      await pumpEventQueue(); // init pull
      socket.triggerConnectedForTest();
      await pumpEventQueue();
      socket.triggerConnectedForTest();
      await pumpEventQueue();

      expect(viewModels['conv-a']?.recoverCount, 3);
    });
  });

  group('ChatEventHandler AI event conversation filter', () {
    test('drops ai_confirm addressed to another conversation', () async {
      final handler = ChatEventHandler(
        'conv-a',
        container.read(_refProvider),
        socket,
        'me',
      )..initForTest();
      addTearDown(handler.dispose);
      await pumpEventQueue();

      socket.handleDispatchForTest({
        'type': SocketEvents.aiConfirm,
        'data': {
          'conversationId': 'conv-b',
          'action': 'withdraw',
          'confirmToken': 'tok-b',
        },
      });
      await pumpEventQueue();

      expect(viewModels['conv-a']?.confirms, isEmpty);
      // conv-b 的 handler 不存在；确认事件也没有被串到它的 view model。
      expect(viewModels['conv-b']?.confirms, isEmpty);
    });

    test('routes ai_confirm for this conversation', () async {
      final handler = ChatEventHandler(
        'conv-a',
        container.read(_refProvider),
        socket,
        'me',
      )..initForTest();
      addTearDown(handler.dispose);
      await pumpEventQueue();

      socket.handleDispatchForTest({
        'type': SocketEvents.aiConfirm,
        'data': {
          'conversationId': 'conv-a',
          'action': 'withdraw',
          'confirmToken': 'tok-a',
        },
      });
      await pumpEventQueue();

      expect(viewModels['conv-a']?.confirms.single.confirmToken, 'tok-a');
    });

    test('events without conversationId still route (legacy payload)', () async {
      final handler = ChatEventHandler(
        'conv-a',
        container.read(_refProvider),
        socket,
        'me',
      )..initForTest();
      addTearDown(handler.dispose);
      await pumpEventQueue();

      socket.handleDispatchForTest({
        'type': SocketEvents.aiConfirm,
        'data': {'action': 'withdraw', 'confirmToken': 'tok-legacy'},
      });
      await pumpEventQueue();

      expect(viewModels['conv-a']?.confirms.single.confirmToken, 'tok-legacy');
    });
  });
}
