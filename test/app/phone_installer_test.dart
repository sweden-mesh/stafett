import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/phone/phone_installer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('where nothing answers, the build may not install its own update: no GitHub check (NEWCOMER-APP-50)', () async {
    expect(await PhoneInstaller().canInstall(), isFalse);
  });
}
