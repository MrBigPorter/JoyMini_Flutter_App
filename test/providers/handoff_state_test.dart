import 'package:flutter_app/ui/chat/providers/chat_view_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ChatViewModel build() {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final provider = Provider<ChatViewModel>(
      (ref) => ChatViewModel('conv-1', ref, autoInit: false),
    );
    return container.read(provider);
  }

  test('setHandoffBanner shows text and null clears it', () {
    final vm = build();
    vm.setHandoffBanner('已转人工，客服会尽快回复');
    expect(vm.state.handoffBanner, '已转人工，客服会尽快回复');
    vm.setHandoffBanner(null);
    expect(vm.state.handoffBanner, isNull);
  });
}
