import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../app/repeater_control.dart';
import '../../app/secrets.dart';
import '../../radio/contact.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';
import '../widgets/sheet.dart';
import 'repeater_controls.dart';
import 'repeater_guidelines.dart';
import 'repeater_lou.dart';
import 'repeater_owner.dart';
import 'repeaters_list.dart';

/// A repeater's address as the card shows it: the first and last 8 hex digits of its key.
String shortAddress(List<int> key) {
  final hex = key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return hex.length <= 16 ? '<$hex>' : '<${hex.substring(0, 8)}…${hex.substring(hex.length - 8)}>';
}

/// The radios on the way to [contact], one name per hop, from the bytes of its path: a contact whose
/// key starts with a hop's bytes gives its name, else the bytes stand in hex.
List<String> wayNames(Contact contact, List<Contact> known) {
  final hops = contact.hops;
  if (hops == null || hops == 0) return const [];
  final size = (contact.outPathLength >> 6) + 1;
  final names = <String>[];
  for (var i = 0; i + size <= contact.outPath.length && names.length < hops; i += size) {
    final hop = contact.outPath.sublist(i, i + size);
    String? name;
    for (final other in known) {
      var same = true;
      for (var j = 0; j < size; j++) {
        if (other.publicKey[j] != hop[j]) {
          same = false;
          break;
        }
      }
      if (same) {
        name = other.name;
        break;
      }
    }
    name ??= hop.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    names.add(name);
  }
  return names;
}

/// The firmware's name in a `ver` answer: what comes before " (Build", or the whole first line.
String firmwareName(String ver) {
  final line = ver.split('\n').first.trim();
  final at = line.indexOf(' (');
  return at < 0 ? line : line.substring(0, at);
}

/// A repeater's card, from the Repeaters tab (NEWCOMER-APP-27, mockups 03-05 and 20). For everyone:
/// what the radio knows of it (where it is, the way to it, its address) and "Log in as owner". There
/// is no guest login. Its owner logs in with the admin password, which the phone remembers only when
/// asked, and only in [Secrets]; the owner's controls follow on the same card.
class RepeaterScreen extends StatefulWidget {
  const RepeaterScreen({super.key, required this.app, required this.contact, required this.now});

  final AppState app;
  final Contact contact;
  final DateTime Function() now;

  @override
  State<RepeaterScreen> createState() => _RepeaterScreenState();
}

class _RepeaterScreenState extends State<RepeaterScreen> {
  bool _owner = false;
  bool _busy = false;
  String? _note;
  String? _firmware;
  LouFirmware? _lou;

  /// The `ver` asked at login: the check reads an Observer's MQTT slots only when it names one.
  Future<String?>? _ver;

  AppState get _app => widget.app;
  Contact get _contact => widget.contact;

  /// A remembered password is tried at once; a refused one opens the sheet that offers to forget
  /// it. With none, the phone's key is tried first: a blank password, which a repeater admits when
  /// the key is in its access list (NEWCOMER-APP-39); only a refusal opens the sheet that asks for
  /// the password.
  Future<void> _logIn() async {
    final kept = await _app.secrets.read(adminPasswordName(_contact));
    if (!mounted) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    final result = await _app.remote.login(_contact, kept ?? '');
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = switch (result) {
        LoginResult.noAnswer => strings.loginNoAnswer,
        LoginResult.outOfReach => strings.remoteOutOfReach,
        LoginResult.radioFull => strings.loginRadioFull,
        _ => null,
      };
    });
    if (result == LoginResult.owner) _becomeOwner();
    if (result == LoginResult.refused) await _openSheet(keptRefused: kept != null);
  }

  /// Logged in: the card turns to the owner's, and the firmware is asked once.
  Future<void> _becomeOwner() async {
    final asked = _ver = _app.remote.command(_contact, 'ver');
    setState(() => _owner = true);
    final ver = await asked;
    if (mounted && ver != null) {
      setState(() {
        _firmware = firmwareName(ver);
        _lou = LouFirmware.parse(_firmware!);
      });
    }
  }

  Future<void> _openSheet({bool keptRefused = false}) async {
    final owner = await showSheet<bool>(
      context,
      (sheet) => LoginSheet(app: _app, contact: _contact, keptRefused: keptRefused),
      tall: true,
    );
    if (mounted && owner == true) await _becomeOwner();
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final contact = _contact;
    final label = repeaterLabel(contact.type);
    final now = widget.now();
    final heard = contact.lastHeard(now)?.toLocal();
    final kind = switch (contact.type) {
      ContactType.room => strings.kindRoom,
      ContactType.sensor => strings.kindSensor,
      _ => strings.kindRepeater,
    };
    String lower(String words) => words.isEmpty ? words : words[0].toLowerCase() + words.substring(1);
    final way = wayNames(contact, _app.known);
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        // One column, not a list: a list drops what scrolls out of sight, and the owner's parts
        // would then ask the repeater for everything again when they come back.
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.l),
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                RepeaterPicture(type: contact.type, size: Shape.pictureProfile),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              contact.name,
                              key: const Key('card-name'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: StafettType.title.copyWith(color: colors.ink),
                            ),
                          ),
                          if (label != null) ...[const SizedBox(width: Space.s), RepeaterLabel(label)],
                        ],
                      ),
                      const SizedBox(height: Space.xs),
                      if (_owner) ...[
                        Text(strings.ownerLoggedIn, key: const Key('owner'), style: muted),
                        if (_firmware != null) Text(strings.ownerFirmware(_firmware!), key: const Key('owner-firmware'), style: muted),
                      ] else
                      Text(
                        heard == null
                            ? kind
                            : strings.cardKindHeard(
                                kind,
                                lower(strings.lastHeard(heard, now, use24Hour: MediaQuery.alwaysUse24HourFormatOf(context))),
                              ),
                        key: const Key('card-kind'),
                        style: muted,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.m),
            if (!_owner) ...[
              FilledButton(
                key: const Key('log-in'),
                onPressed: _busy ? null : _logIn,
                child: Text(_busy ? strings.loggingIn : strings.loginAsOwner),
              ),
              if (_note != null) ...[
                const SizedBox(height: Space.s),
                Text(_note!, key: const Key('card-note'), style: StafettType.metaBold.copyWith(color: colors.warning)),
              ],
            ] else
              ...[
                OwnerStatus(app: _app, contact: contact, now: widget.now),
                GuidelineCheck(app: _app, contact: contact, now: widget.now, version: _ver),
                const Divider(height: Space.xl),
                OwnerControls(app: _app, contact: contact, now: widget.now),
                if (_lou != null) LouSection(app: _app, contact: contact, firmware: _lou!),
                const SizedBox(height: Space.l),
              ],
            _CardLabel(strings.cardWhere),
            Text(
              contact.latitude == 0 && contact.longitude == 0
                  ? strings.cardNoPosition
                  : '${contact.latitude.toStringAsFixed(4)}, ${contact.longitude.toStringAsFixed(4)}',
              key: const Key('card-where'),
              style: body,
            ),
            _CardLabel(strings.cardWay),
            Text(contact.hops == 0 ? strings.cardWayDirect : routeWords(contact), key: const Key('card-way'), style: body),
            if (way.isNotEmpty) ...[const SizedBox(height: Space.xs), WayList(way)],
            _CardLabel(strings.cardAddress),
            Text(shortAddress(contact.publicKey), key: const Key('card-address'), style: body.copyWith(fontFamily: StafettType.mono)),
            const SizedBox(height: Space.l),
            Text(contact.type == ContactType.room ? strings.cardRoomWhy : strings.cardOwnerOnly, style: muted),
          ],
          ),
        ),
      ),
    );
  }
}

/// The radios on the way, one per line, joined by a dotted line (operator 2026-12-20).
class WayList extends StatelessWidget {
  const WayList(this.names, {super.key});

  final List<String> names;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Column(
      key: const Key('way-list'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < names.length; i++) ...[
          if (i > 0)
            Padding(
              padding: const EdgeInsets.only(left: Space.s - 1),
              child: Column(
                children: [
                  for (var dot = 0; dot < 4; dot++)
                    Container(width: 2, height: 2, margin: const EdgeInsets.symmetric(vertical: 1.5), color: colors.inkMuted),
                ],
              ),
            ),
          Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(left: Space.xs),
                child: Container(width: 10, height: 10, decoration: BoxDecoration(shape: BoxShape.circle, color: colors.inkMuted)),
              ),
              const SizedBox(width: Space.m),
              Text(names[i], style: StafettType.meta.copyWith(color: colors.inkMuted)),
            ],
          ),
        ],
      ],
    );
  }
}

class _CardLabel extends StatelessWidget {
  const _CardLabel(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Space.l, bottom: Space.xs),
      child: Text(words, style: StafettType.metaBold.copyWith(color: StafettColors.of(context).inkMuted)),
    );
  }
}

/// The login sheet: the admin password, "Remember it on this phone" (ticked at first), "Log in". It
/// logs in itself and closes with true for the owner. A refused password says so; one the phone
/// remembered ([keptRefused]) is offered to be forgotten, which touches this phone only. The
/// password is kept only after the repeater took it, and only when the tick is on; a login with the
/// tick off forgets any kept one.
class LoginSheet extends StatefulWidget {
  const LoginSheet({super.key, required this.app, required this.contact, this.keptRefused = false});

  final AppState app;
  final Contact contact;
  final bool keptRefused;

  @override
  State<LoginSheet> createState() => _LoginSheetState();
}

class _LoginSheetState extends State<LoginSheet> {
  final TextEditingController _password = TextEditingController();
  late bool _keptRefused = widget.keptRefused;
  bool _remember = true;
  bool _shown = false;
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  String get _name => adminPasswordName(widget.contact);

  Future<void> _forget() async {
    await widget.app.secrets.delete(_name);
    if (mounted) setState(() => _keptRefused = false);
  }

  Future<void> _tryKept() async {
    final kept = await widget.app.secrets.read(_name);
    if (kept == null) {
      if (mounted) setState(() => _keptRefused = false);
      return;
    }
    await _logIn(kept, keep: false);
  }

  Future<void> _logIn(String password, {required bool keep}) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final result = await widget.app.remote.login(widget.contact, password);
    if (result == LoginResult.owner && keep) {
      if (_remember) {
        await widget.app.secrets.write(_name, password);
      } else {
        await widget.app.secrets.delete(_name);
      }
    }
    if (!mounted) return;
    if (result == LoginResult.owner) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _problem = switch (result) {
        LoginResult.noAnswer => strings.loginNoAnswer,
        LoginResult.outOfReach => strings.remoteOutOfReach,
        LoginResult.radioFull => strings.loginRadioFull,
        _ => null,
      };
      if (result == LoginResult.refused && !_keptRefused) _problem = strings.loginWrongTyped;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    return SafeArea(
      top: false,
      minimum: EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.m + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(strings.loginTitle(widget.contact.name), style: StafettType.bodyBold.copyWith(color: colors.ink)),
            const SizedBox(height: Space.s),
            if (_keptRefused) ...[
              _Fault(strings.loginWrong, strings.loginWrongKept, key: const Key('login-wrong-kept')),
              const SizedBox(height: Space.s),
              Padding(padding: const EdgeInsets.only(left: Space.l + Space.xs), child: Text(strings.loginForgetWhy, style: muted)),
              const SizedBox(height: Space.m),
              FilledButton(key: const Key('login-forget'), onPressed: _busy ? null : _forget, child: Text(strings.loginForget)),
              const SizedBox(height: Space.s),
              OutlinedButton(key: const Key('login-try-again'), onPressed: _busy ? null : _tryKept, child: Text(strings.loginTryAgain)),
            ] else ...[
              Text(strings.loginWhy, style: body),
              const SizedBox(height: Space.m),
              TextField(
                key: const Key('login-password'),
                controller: _password,
                obscureText: !_shown,
                autofocus: true,
                enableSuggestions: false,
                autocorrect: false,
                style: body,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: strings.loginPassword,
                  suffixIcon: IconButton(
                    tooltip: _shown ? strings.loginHide : strings.loginShow,
                    icon: Icon(_shown ? Icons.visibility_off : Icons.visibility),
                    onPressed: () => setState(() => _shown = !_shown),
                  ),
                ),
              ),
              if (_problem == strings.loginWrongTyped) ...[
                const SizedBox(height: Space.s),
                _Fault(strings.loginWrong, strings.loginWrongTyped, key: const Key('login-wrong')),
              ],
              const SizedBox(height: Space.s),
              CheckboxListTile(
                key: const Key('login-remember'),
                value: _remember,
                onChanged: (on) => setState(() => _remember = on ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: Text(strings.loginRemember, style: body),
                subtitle: Text(strings.loginRememberWhy, style: muted),
              ),
              const SizedBox(height: Space.m),
              FilledButton(
                key: const Key('login-button'),
                onPressed: _busy || _password.text.isEmpty ? null : () => _logIn(_password.text, keep: true),
                child: Text(_busy ? strings.loggingIn : strings.loginButton),
              ),
            ],
            if (_problem != null && _problem != strings.loginWrongTyped) ...[
              const SizedBox(height: Space.s),
              Text(_problem!, key: const Key('login-problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
            ],
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(strings.cancel)),
          ],
        ),
      ),
    );
  }
}

/// A fault in two parts, as the app writes one: the red disc, what happened in bold red, then what
/// it means.
class _Fault extends StatelessWidget {
  const _Fault(this.what, this.more, {super.key});

  final String what;
  final String more;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(padding: EdgeInsets.only(top: 5, right: Space.s), child: ExcludeSemantics(child: DeliveryMark.fault())),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: what, style: StafettType.bodyBold.copyWith(color: colors.warning)),
                TextSpan(text: ' $more'),
              ],
            ),
            style: StafettType.body.copyWith(color: colors.ink),
          ),
        ),
      ],
    );
  }
}
