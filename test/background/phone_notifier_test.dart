import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/background/notifier.dart';
import 'package:stafett/src/background/phone/phone_notifier.dart';
import 'package:stafett/src/store/chat_store.dart';

/// What the Dart side hands to Android for an alarm and for a message (Notices.kt decides nothing).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('stafett/notices');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final group = ConversationId.parse('c:0011223344556677');

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  MessageNotice notice({required bool alarm}) =>
      MessageNotice(conversation: group, title: 'T', text: 'x', count: 1, countWords: null, quiet: false, alarm: alarm);

  test('an alarm has a channel and a place of its own, a message the ordinary ones; both open the chat', () async {
    final notifier = PhoneNotifier();
    await notifier.showMessage(notice(alarm: true));
    await notifier.showMessage(notice(alarm: false));
    final [alarm, message] = [for (final c in calls) if (c.method == 'show') c.arguments as Map];
    expect([alarm['alarm'], alarm['channelName'], alarm['tag'], alarm['open']], [true, 'Alarms', 'alarm:${group.value}', group.value]);
    expect([message['alarm'], message['channelName'], message['tag'], message['open']], [null, 'New messages', group.value, group.value]);
  });

  test('a chat that is opened loses both', () async {
    await PhoneNotifier().clearMessage(group);
    expect([for (final c in calls) if (c.method == 'cancel') (c.arguments as Map)['tag']], [group.value, 'alarm:${group.value}']);
  });
}
