import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'theme/stafett_theme.dart';

/// Where the bundled font's licence is kept.
const String fontLicenceAsset = 'assets/fonts/OFL.txt';

/// Adds the bundled font's licence (SIL Open Font License 1.1) to the ones Flutter collects from the
/// packages, so that the "Licences" page shows it. The packages' own are found by Flutter; a font
/// that is only a file in the app is not. To be called once, when the app starts.
void registerLicences({AssetBundle? bundle}) {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [StafettType.family], await (bundle ?? rootBundle).loadString(fontLicenceAsset));
  });
}
