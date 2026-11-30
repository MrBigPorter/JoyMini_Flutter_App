import 'package:flutter_app/core/constants/socket_events.dart';
import 'package:flutter_app/core/services/socket/socket_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SocketService dispatch routing', () {
    test('ai_confirm and ai_action_result enter the AI handler path', () async {
      final socket = SocketService();
      final events = <Map<String, dynamic>>[];
      final subscription = socket.aiEventStream.listen(events.add);
      addTearDown(subscription.cancel);

      socket.handleDispatchForTest({
        'type': SocketEvents.aiConfirm,
        'data': {'action': 'withdraw', 'confirmToken': 'tok'},
      });
      socket.handleDispatchForTest({
        'type': SocketEvents.aiActionResult,
        'data': {'action': 'withdraw', 'success': true, 'message': 'ok'},
      });
      // An unrelated type must not leak into the AI stream.
      socket.handleDispatchForTest({
        'type': 'unknown_event',
        'data': {},
      });

      await pumpEventQueue();

      expect(events, hasLength(2));
      expect(events[0]['type'], SocketEvents.aiConfirm);
      expect(events[1]['type'], SocketEvents.aiActionResult);
    });

    test('payload data is forwarded unchanged', () async {
      final socket = SocketService();
      final events = <Map<String, dynamic>>[];
      final subscription = socket.aiEventStream.listen(events.add);
      addTearDown(subscription.cancel);

      socket.handleDispatchForTest({
        'type': SocketEvents.aiActionResult,
        'data': {'action': 'claim_coupon', 'success': false, 'message': '失败'},
      });

      await pumpEventQueue();

      expect(events.single['data'], {
        'action': 'claim_coupon',
        'success': false,
        'message': '失败',
      });
    });
  });
}
