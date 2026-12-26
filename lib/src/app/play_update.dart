import '../store/chat_store.dart';
import 'app_update.dart';

/// The Play build's update (backlog NEWCOMER-APP-23): Google Play fetches the newer version while the
/// app is in use, and the app restarts into it when the person presses "Restart to update".
///
/// [Updates] drives it as it drives GitHub's: this is its [UpdateSource] and its [Installer]. What
/// Play is asked goes through [PlayStore], a few lines of Android code that only the Play build has.
/// Nothing is fetched before the person pressed "Update" and said yes to Play's own question.
class PlayUpdate implements UpdateSource, Installer {
  PlayUpdate(this.play, this.store);

  final PlayStore play;

  @override
  final ChatStore store;

  @override
  Future<UpdateOffer?> check({bool always = false}) async {
    final found = await play.newer();
    return found == null ? null : UpdateOffer.play(found.code, ready: found.fetched);
  }

  @override
  Future<UpdateFetch> fetch(UpdateOffer offer, String folder, {UpdateProgress? progress}) async =>
      switch (await play.fetch(progress ?? (_, _) {})) {
        PlayFetch.fetched => const UpdateFetch.restart(),
        PlayFetch.declined => const UpdateFetch.declined(),
        PlayFetch.failed => const UpdateFetch.failed(),
      };

  /// Play keeps the file itself.
  @override
  Future<String?> folder() async => '';

  @override
  Future<bool> canInstall() async => true;

  /// Restarts the app into what Play fetched.
  @override
  Future<InstallStart> install(String path) async => await play.restart() ? InstallStart.started : InstallStart.failed;
}

/// What became of a fetch by Play.
enum PlayFetch { fetched, declined, failed }

/// Google Play's update of this app, as the phone's Play Store knows it.
abstract interface class PlayStore {
  /// The newer build Play has for this phone and whether it is fetched already. Null for none, and
  /// where Play does not answer.
  Future<({int code, bool fetched})?> newer();

  /// Asks the person, in Play's own window, and fetches it. [progress] hears bytes so far and in all.
  Future<PlayFetch> fetch(UpdateProgress progress);

  /// Restarts the app into the fetched build. False when Play could not.
  Future<bool> restart();
}
