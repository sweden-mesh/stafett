/// What Android answered when the app asked for a permission.
enum Permit {
  granted,

  /// Refused this time. Asking again shows Android's question again.
  refused,

  /// Refused so that Android no longer asks. Only the phone's settings change it.
  refusedForGood,
}

/// The phone's permissions and settings pages as the first run needs them, and nothing more. The
/// real one is `HandlerPermissions` (the only file that knows the permission package); the tests
/// have a fake.
abstract class PhonePermissions {
  /// Whether this phone's Android ties the search for Bluetooth radios to the location permission
  /// (Android 11 and older). [hasBluetooth] and [askBluetooth] are then about that permission.
  Future<bool> scanNeedsLocation();

  /// Whether the phone's location switch is on. Where [scanNeedsLocation], a search with the
  /// switch off finds nothing, and Android says nothing about it. True where the search does not
  /// need it, and where the phone does not say.
  Future<bool> locationIsOn();

  /// Whether the app may already find and connect to nearby devices. Asks nothing.
  Future<bool> hasBluetooth();

  /// Shows Android's question for nearby devices; where [scanNeedsLocation], its question for location.
  Future<Permit> askBluetooth();

  /// Whether the app may already show notifications. Asks nothing.
  Future<bool> hasNotifications();

  /// Shows Android's question for notifications (Android 13 and newer; older versions answer granted).
  Future<Permit> askNotifications();

  /// Opens the phone's settings page for this app.
  Future<void> openAppSettings();

  /// Opens the phone's Bluetooth settings.
  Future<void> openBluetoothSettings();

  /// Opens the phone's location settings, where its location switch is.
  Future<void> openLocationSettings();
}
