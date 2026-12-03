import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/ui/licences.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the font\'s licence is bundled with the app', () async {
    final text = await rootBundle.loadString(fontLicenceAsset);
    expect(text, contains('SIL Open Font License, Version 1.1'));
    expect(text, contains('Atkinson Hyperlegible Next'));
  });

  test('it is registered once, under the font\'s name, with the licence\'s own text', () async {
    Future<List<LicenseEntry>> ofTheFont() =>
        LicenseRegistry.licenses.where((entry) => entry.packages.contains(StafettType.family)).toList();
    expect(await ofTheFont(), isEmpty, reason: 'Flutter does not find a font that is only a file');
    registerLicences();
    final entries = await ofTheFont();
    expect(entries, hasLength(1));
    expect(entries.single.packages, [StafettType.family]);
    final text = entries.single.paragraphs.map((paragraph) => paragraph.text).join('\n');
    expect(text, contains('SIL Open Font License, Version 1.1'));
    expect(text, contains('PERMISSION & CONDITIONS'));
  });
}
