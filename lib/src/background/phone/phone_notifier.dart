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

  static Map<String, Object?> get _serviceChannel => {
    'channelName': strings.serviceChannel,
    'channelAbout': strings.serviceChannelAbout,
  };
  static Map<String, Object?> get _messagesChannel => {
    'channelName': strings.messagesChannel,
    'channelAbout': strings.messagesChannelAbout,
  };

  /// One listener, the app's shell: a tap that started the app waits here until it listens.
  final StreamController<ConversationId> _opened = StreamController<ConversationId>();

  @override
  Stream<ConversationId> get opened => _opened.stream;

  final StreamController<void> _disconnects = StreamController<void>.broadcast();

  @override
  Stream<void> get disconnects => _disconnects.stream;

  void _open(Object? conversation) {
    if (conversation is! String) return;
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
    ..._messagesChannel,
    'tag': notice.conversation.value,
    'open': notice.conversation.value,
    'title': notice.title,
    'text': notice.text,
    'count': notice.count,
    'countWords': notice.countWords,
    'quiet': notice.quiet,
  });

  @override
  Future<void> clearMessage(ConversationId conversation) => _ask<void>('cancel', {'tag': conversation.value});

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
}
