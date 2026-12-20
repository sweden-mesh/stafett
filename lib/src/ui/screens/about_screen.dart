import 'package:flutter/material.dart';

import '../../app/version.dart';
import '../../report/outside.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';

/// "About Stafett", opened from Settings (NEWCOMER-APP-29): who makes it, the promise on personal
/// data in one line, the version, the source and its licence, and a way to support the work.
///
/// Every link leaves the app by the phone's browser ([Outside.open]), which takes only https. Where
/// there is no [outside] the links are not shown: the words still are.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key, this.outside});

  final Outside? outside;

  static final Uri source = Uri.parse('https://github.com/sweden-mesh/stafett');
  static final Uri kofi = Uri.parse('https://ko-fi.com/H8P62CRRAT');

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final outside = this.outside;
    return Scaffold(
      appBar: AppBar(title: Text(strings.aboutApp)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.l, Space.l),
          children: [
            Semantics(
              header: true,
              child: Text(strings.aboutMaker, key: const Key('about-maker'), style: StafettType.title.copyWith(color: colors.ink)),
            ),
            const SizedBox(height: Space.s),
            Text(strings.aboutMakerWords, key: const Key('about-maker-words'), style: body),
            const SizedBox(height: Space.m),
            Text(strings.aboutPrivacy, key: const Key('about-privacy'), style: StafettType.bodyBold.copyWith(color: colors.ink)),
            if (outside != null) ...[
              const SizedBox(height: Space.l),
              FilledButton(
                key: const Key('about-kofi'),
                onPressed: () => outside.open(kofi),
                child: Text(strings.aboutKofi),
              ),
            ],
            const SizedBox(height: Space.l),
            Text(strings.runningVersion(stafettVersion), key: const Key('about-version'), style: body),
            const SizedBox(height: Space.xs),
            Text(strings.aboutLicence, key: const Key('about-licence'), style: muted),
            if (outside != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('about-source'),
                  // The button's own padding, taken back, brings the words to the margin.
                  style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 0)),
                  onPressed: () => outside.open(source),
                  child: Text(strings.aboutSource),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
