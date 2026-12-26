import 'dart:async';

import 'package:flutter/widgets.dart';

import '../radio/group_link.dart';

/// The private-group links the phone hands to the app: from a QR code read by the phone's own
/// camera, or a link tapped in another app. The app has no camera of its own.
///
/// A link is only an offer. Nothing is joined before the person says so on the screen.
class GroupLinks {
  final StreamController<GroupLink> _offers = StreamController<GroupLink>.broadcast();
  GroupLink? _waiting;

  /// Every group offered while somebody listens.
  Stream<GroupLink> get offers => _offers.stream;

  /// Takes a link's text. True when it was a group's link; anything else is dropped.
  bool offer(String text) {
    final group = GroupLink.tryParse(text);
    if (group == null) return false;
    _waiting = group;
    _offers.add(group);
    return true;
  }

  /// The last group offered that nobody has taken yet: the one the app was started with.
  GroupLink? takeWaiting() {
    final group = _waiting;
    _waiting = null;
    return group;
  }

  Future<void> dispose() => _offers.close();
}

/// Hears the links the phone opens the app with while it runs. Registered before the app's own
/// widgets, so a `meshcore:` link never reaches the navigator as a page to show. Nor does the
/// address of a tapped notification, which Android passes on in the same way: the notifier has
/// said already what to open, and the navigator would fail on a page it does not have.
class PhoneLinks with WidgetsBindingObserver {
  PhoneLinks(this.links);

  final GroupLinks links;

  /// The scheme `Notices.kt` gives the tap on a notification.
  static const String notice = 'stafett-open';

  /// True for every `meshcore:` link, also one that is no group: it is nobody else's to handle.
  bool take(Uri uri) {
    if (uri.scheme == notice) return true;
    if (uri.scheme.toLowerCase() != GroupLink.scheme) return false;
    links.offer(uri.toString());
    return true;
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async => take(routeInformation.uri);
}
