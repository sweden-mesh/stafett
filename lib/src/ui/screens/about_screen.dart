import 'package:flutter/material.dart';

import '../../app/version.dart';
import '../../report/outside.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/settings_row.dart';

/// "About Stafett", opened from Settings (NEWCOMER-APP-29, NEWCOMER-APP-60): who makes it, the
/// version and where updates come from, a way to support the work, and three rows: the promise on
/// personal data, the licences, the source.
///
/// Every link leaves the app by the phone's browser ([Outside.open]), which takes only https. Where
/// there is no [outside] the links are not shown: the words still are.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key, this.outside, this.updatesFrom});

  final Outside? outside;

  /// Where this build looks for a newer Stafett, in words. Null when it does not look.
  final String? updatesFrom;

  static final Uri source = Uri.parse('https://github.com/sweden-mesh/stafett');
  static final Uri kofi = Uri.parse('https://ko-fi.com/H8P62CRRAT');

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final outside = this.outside;
    return Scaffold(
      appBar: AppBar(title: Text(strings.aboutApp)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(top: Space.s, bottom: Space.l),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(strings.aboutMaker, key: const Key('about-maker'), style: StafettType.title.copyWith(color: colors.ink)),
                  ),
                  const SizedBox(height: Space.s),
                  Text(strings.aboutMakerWords, key: const Key('about-maker-words'), style: body),
                  const SizedBox(height: Space.m),
                  _Fact(strings.aboutVersion, stafettVersion, valueKey: const Key('about-version')),
                  if (updatesFrom case final from?) _Fact(strings.aboutUpdates, from, valueKey: const Key('about-updates')),
                  if (outside != null) ...[
                    const SizedBox(height: Space.l),
                    FilledButton(
                      key: const Key('about-kofi'),
                      onPressed: () => outside.open(kofi),
                      child: Text(strings.aboutKofi),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Space.l),
            SettingsRow(title: strings.aboutPrivacyTitle, what: strings.aboutPrivacy, whatKey: const Key('about-privacy')),
            SettingsRow(
              key: const Key('about-licences'),
              title: strings.licences,
              what: strings.aboutLicence,
              whatKey: const Key('about-licence'),
              onTap: () => showLicensePage(context: context, applicationName: appName),
            ),
            if (outside != null) SettingsRow(key: const Key('about-source'), title: strings.aboutSource, onTap: () => outside.open(source)),
          ],
        ),
      ),
    );
  }
}

/// One fact: what it is at the left, muted, and its value at the right.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {required this.valueKey});

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: StafettType.meta.copyWith(color: colors.inkMuted)),
            const SizedBox(width: Space.m),
            Expanded(
              child: Text(value, key: valueKey, textAlign: TextAlign.end, style: StafettType.meta.copyWith(color: colors.ink)),
            ),
          ],
        ),
      ),
    );
  }
}
