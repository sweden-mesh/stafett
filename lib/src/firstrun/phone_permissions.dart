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
  /// Whether the app may already find and connect to nearby devices. Asks nothing.
  Future<bool> hasBluetooth();

  /// Shows Android's question for nearby devices.
  Future<Permit> askBluetooth();

  /// Whether the app may already show notifications. Asks nothing.
  Future<bool> hasNotifications();

  /// Shows Android's question for notifications (Android 13 and newer; older versions answer granted).
  Future<Permit> askNotifications();

  /// Opens the phone's settings page for this app.
  Future<void> openAppSettings();

  /// Opens the phone's Bluetooth settings.
  Future<void> openBluetoothSettings();
}
