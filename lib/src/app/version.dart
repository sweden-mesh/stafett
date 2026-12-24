/// The app's version, shown at the bottom of Settings, under "Advanced" ("Running Stafett v…"), as
/// chat apps keep theirs, so a tester can tell which build a phone has. Kept equal to pubspec.yaml's
/// `version:` without the build number; a test (test/app/version_test.dart) fails when the two differ.
const String stafettVersion = '0.1.0-beta.20';
