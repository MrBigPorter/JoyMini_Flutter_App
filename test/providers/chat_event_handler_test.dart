import 'package:flutter_app/core/services/socket/socket_service.dart';
import 'package:flutter_app/ui/chat/handlers/chat_event_handler.dart';
import 'package:flutter_app/ui/chat/providers/chat_view_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingChatViewModel extends ChatViewModel {
  _RecordingChatViewModel(String conversationId, Ref ref)
    : super(conversationId, ref, autoInit: false);

  int syncCount = 0;
  final List<String> tokens = [];

  @override
  Future<void> performIncrementalSync() async {
    syncCount += 1;
  }

  @override
  void updateAiToken(String token) {
    if (token.isNotEmpty) tokens.add(token);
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
}
