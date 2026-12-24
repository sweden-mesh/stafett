import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../scope/group_region.dart';
import '../../store/chat_store.dart';
import '../screens/my_radio_screen.dart' show regionNameTyped;
import '../strings.dart';
import '../theme/stafett_theme.dart';
import 'sheet.dart';

/// "Region for this group", from a group's page (backlog NEWCOMER-APP-15, NEWCOMER-APP-52).
///
/// The sheet says the region the group's messages carry now and why: from the group's name, chosen
/// here, or the same as the app. Under it the choices, a ring before each and a dot in the one that
/// holds: from the group's name (only when its name gives one), the same as the app, no region, or a
/// region typed, read as the field on Settings reads it. A choice holds at once; nothing is sent to
/// the radio until a message is.
Future<void> showGroupRegionSheet(BuildContext context, {required AppState app, required ConversationId group, required String name}) =>
    showSheet<void>(context, (_) => GroupRegionSheet(app: app, group: group, name: name), tall: true);

/// The region [group]'s messages carry now and why, in a sentence: from its [name], chosen, or the
/// same as the app.
String groupRegionInUse(AppState app, ConversationId group, String name) {
  final inUse = app.groupRegions.of(group).inUse(name);
  final region = inUse.region;
  switch (inUse.why) {
    case GroupRegionWhy.name:
      return strings.groupRegionFromName(wholeRegions(region!));
    case GroupRegionWhy.chosen:
      return region == null ? strings.regionChosenNone : strings.regionChosen(region);
    case GroupRegionWhy.app:
      final scope = app.status.scope.scope;
      return scope == null ? strings.groupRegionSameAsAppNone : strings.groupRegionSameAsApp(scope);
  }
}

class GroupRegionSheet extends StatefulWidget {
  const GroupRegionSheet({super.key, required this.app, required this.group, required this.name});

  final AppState app;
  final ConversationId group;

  /// The group's name, as the radio has it.
  final String name;

  @override
  State<GroupRegionSheet> createState() => _GroupRegionSheetState();
}

class _GroupRegionSheetState extends State<GroupRegionSheet> {
  late final TextEditingController _typed;
  final FocusNode _field = FocusNode();

  @override
  void initState() {
    super.initState();
    _typed = TextEditingController(text: widget.app.groupRegions.of(widget.group).name ?? '');
  }

  @override
  void dispose() {
    _typed.dispose();
    _field.dispose();
    super.dispose();
  }

  void _choose(GroupRegion region) {
    widget.app.groupRegions.set(widget.group, region);
    setState(() {});
  }

  void _useTyped() {
    final name = regionNameTyped(_typed.text);
    if (name == null) return;
    _field.unfocus();
    _choose(GroupRegion.named(name));
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final chosen = widget.app.groupRegions.of(widget.group);
    final fromName = regionFromGroupName(widget.name);
    final typed = _typed.text.trim();
    final named = regionNameTyped(typed);
    final bad = typed.isNotEmpty && named == null;
    return StreamBuilder<AppStatus>(
      stream: widget.app.statuses,
      builder: (context, _) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.only(top: Space.l, bottom: Space.m + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                child: Semantics(
                  header: true,
                  child: Text(strings.groupRegion, style: StafettType.bodyBold.copyWith(color: colors.ink)),
                ),
              ),
              const SizedBox(height: Space.xs),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                child: Text(strings.groupRegionWhat, style: muted),
              ),
              const SizedBox(height: Space.s),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                child: Text(groupRegionInUse(widget.app, widget.group, widget.name), key: const Key('group-region-in-use'), style: body),
              ),
              const SizedBox(height: Space.s),
              if (fromName != null)
                _Ring(
                  key: const Key('group-region-name'),
                  title: strings.groupRegionByName(wholeRegions(fromName)),
                  what: strings.groupRegionByNameWhat,
                  chosen: chosen.isAutomatic,
                  onTap: () => _choose(const GroupRegion.automatic()),
                ),
              _Ring(
                key: const Key('group-region-app'),
                title: strings.groupRegionApp,
                what: strings.groupRegionAppWhat,
                chosen: chosen.isApp || (chosen.isAutomatic && fromName == null),
                onTap: () => _choose(fromName == null ? const GroupRegion.automatic() : const GroupRegion.app()),
              ),
              _Ring(
                key: const Key('group-region-none'),
                title: strings.regionNone,
                what: strings.groupRegionNoneWhat,
                chosen: chosen.isNone,
                onTap: () => _choose(const GroupRegion.none()),
              ),
              _Ring(
                key: const Key('group-region-named'),
                title: strings.regionNamed,
                what: strings.groupRegionNamedWhat,
                chosen: chosen.name != null,
                onTap: _field.requestFocus,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(_Ring.wordsAt, 0, Space.m, 0),
                child: Semantics(
                  label: strings.regionNameHint,
                  child: TextField(
                    key: const Key('group-region-field'),
                    controller: _typed,
                    focusNode: _field,
                    style: body,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _useTyped(),
                    decoration: InputDecoration(hintText: strings.regionNameHint),
                  ),
                ),
              ),
              const SizedBox(height: Space.s),
              Padding(
                padding: const EdgeInsets.fromLTRB(_Ring.wordsAt, 0, Space.l, 0),
                child: Text(
                  bad ? strings.regionNameBad : strings.regionNameForm,
                  key: const Key('group-region-form'),
                  style: bad ? StafettType.metaBold.copyWith(color: colors.warning) : muted,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(_Ring.wordsAt, Space.s, Space.m, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    key: const Key('group-region-use'),
                    onPressed: named == null || named == chosen.name ? null : _useTyped,
                    child: Text(strings.useRegion),
                  ),
                ),
              ),
              const SizedBox(height: Space.m),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                child: TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(strings.groupRegionClose)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One choice: a ring, a dot in it when it holds, its title and one line on what it does. The look
/// of the region's choices on Settings.
class _Ring extends StatelessWidget {
  const _Ring({super.key, required this.title, required this.what, required this.chosen, required this.onTap});

  final String title;
  final String what;
  final bool chosen;
  final VoidCallback onTap;

  static const double ring = 24;
  static const double wordsAt = Space.m + ring + Space.m;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Semantics(
      button: true,
      selected: chosen,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Shape.row),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Container(
                    key: chosen ? const Key('group-region-dot') : null,
                    width: ring,
                    height: ring,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: chosen ? colors.ink : colors.rule, width: chosen ? 2 : Shape.line),
                    ),
                    child: chosen
                        ? DecoratedBox(
                            decoration: BoxDecoration(shape: BoxShape.circle, color: colors.ink),
                            child: const SizedBox(width: ring / 2, height: ring / 2),
                          )
                        : null,
                  ),
                ),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text(title, style: StafettType.bodyBold.copyWith(color: colors.ink))),
                          if (chosen) Text(strings.chosen, style: StafettType.metaBold.copyWith(color: colors.ink)),
                        ],
                      ),
                      const SizedBox(height: Space.xs),
                      Text(what, style: StafettType.meta.copyWith(color: colors.inkMuted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
