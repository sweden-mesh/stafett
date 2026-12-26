import 'dart:async';

import 'package:flutter/services.dart';

import '../../store/chat_store.dart';
import '../../ui/strings.dart';
import '../notifier.dart';

/// The phone's notifications and its foreground service, through the app's own few lines of
/// Android code (`Notices.kt`, `LinkService.kt`). Thin on purpose: what is shown, when, and in
/// which words is decided by the callers, which are tested with a fake; this file only hands it
/// over. On a phone that is not Android every call does nothing.
class PhoneNotifier implements Notifier {
  PhoneNotifier() {
    _phone.setMethodCallHandler((call) async {
      if (call.method == 'opened') _open(call.arguments);
      if (call.method == 'disconnect') _disconnects.add(null);
    });
    _ask<Object?>('launch').then(_open);
  }

  static const MethodChannel _phone = MethodChannel('stafett/notices');

  /// The tag of the one "radio disconnected" notification; a conversation's is its id.
  static const String radioTag = 'radio';

  /// The tag of the notification of the person's own alarm that was given up, and what its tap carries.
  static const String givenUpTag = 'alarm-given-up';

  static Map<String, Object?> get _serviceChannel => {
    'channelName': strings.serviceChannel,
    'channelAbout': strings.serviceChannelAbout,
  };
  static Map<String, Object?> get _messagesChannel => {
    'channelName': strings.messagesChannel,
    'channelAbout': strings.messagesChannelAbout,
  };

  /// Alarms have a channel of their own: it pops up from the start, and the owner can let it, and
  /// only it, through the phone's do-not-disturb.
  static Map<String, Object?> get _alarmsChannel => {
    'channelName': strings.alarmsChannel,
    'channelAbout': strings.alarmsChannelAbout,
    'alarm': true,
  };

  /// The tag of a conversation's alarm, which is beside the conversation's own notification.
  static String alarmTag(ConversationId conversation) => 'alarm:${conversation.value}';

  /// One listener, the app's shell: a tap that started the app waits here until it listens.
  final StreamController<ConversationId> _opened = StreamController<ConversationId>();

  @override
  Stream<ConversationId> get opened => _opened.stream;

  /// As [_opened]: a tap can have started the app.
  final StreamController<void> _alarmOpened = StreamController<void>();

  @override
  Stream<void> get alarmOpened => _alarmOpened.stream;

  final StreamController<void> _disconnects = StreamController<void>.broadcast();

  @override
  Stream<void> get disconnects => _disconnects.stream;

  void _open(Object? conversation) {
    if (conversation is! String) return;
    if (conversation == givenUpTag) return _alarmOpened.add(null);
    try {
      _opened.add(ConversationId.parse(conversation));
    } on ArgumentError {
      // Not a conversation: the tap opens the app and nothing more.
    }
  }

  static Future<T?> _ask<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await _phone.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> keepAlive(NoticeWords words) async =>
      await _ask<bool>('serviceStart', {..._serviceChannel, 'title': words.title, 'text': words.text, 'button': words.button}) ??
      false;

  @override
  Future<void> letGo() => _ask<void>('serviceStop');

  @override
  Future<void> showMessage(MessageNotice notice) => _ask<void>('show', {
    ...(notice.alarm ? _alarmsChannel : _messagesChannel),
    'tag': notice.alarm ? alarmTag(notice.conversation) : notice.conversation.value,
    'open': notice.conversation.value,
    'title': notice.title,
    'text': notice.text,
    'count': notice.count,
    'countWords': notice.countWords,
    'quiet': notice.quiet,
  });

  @override
  Future<void> clearMessage(ConversationId conversation) async {
    await _ask<void>('cancel', {'tag': conversation.value});
    await _ask<void>('cancel', {'tag': alarmTag(conversation)});
  }

  @override
  Future<void> showRadioGone(NoticeWords words) => _ask<void>('show', {
    ..._messagesChannel,
    'tag': radioTag,
    'title': words.title,
    'text': words.text,
    'count': 1,
    'quiet': false,
  });

  @override
  Future<void> clearRadioGone() => _ask<void>('cancel', {'tag': radioTag});

  @override
  Future<void> showAlarmGivenUp(NoticeWords words) => _ask<void>('show', {
    ..._alarmsChannel,
    'tag': givenUpTag,
    'open': givenUpTag,
    'title': words.title,
    'text': words.text,
    'count': 1,
    'quiet': false,
  });

  @override
  Future<void> clearAlarmGivenUp() => _ask<void>('cancel', {'tag': givenUpTag});
}
