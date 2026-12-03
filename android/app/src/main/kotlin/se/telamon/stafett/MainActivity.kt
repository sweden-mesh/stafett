package se.telamon.stafett

import android.content.Intent
import android.os.Build
import android.provider.Settings
import com.meshcore.meshcore_open.MeshcoreUsbFunctions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // The USB bridge is upstream's file, kept unchanged in its own package.
    private val usbFunctions by lazy { MeshcoreUsbFunctions(this) }
    private var notices: Notices? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        usbFunctions.configureFlutterEngine(flutterEngine)
        notices = Notices(this, flutterEngine.dartExecutor.binaryMessenger)
        // The phone's Bluetooth settings, where an old pairing is removed, and the Android version,
        // which decides what the search for radios needs permission for.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stafett/phone")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openBluetoothSettings" -> {
                        startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                        result.success(null)
                    }
                    // Where the phone's location switch is. Android 11 and older find no radio with it off.
                    "openLocationSettings" -> {
                        startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                        result.success(null)
                    }
                    "androidVersion" -> result.success(Build.VERSION.SDK_INT)
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        notices?.onNewIntent(intent)
    }

    override fun onDestroy() {
        // The Dart side ends with this screen, and the link with it: a service left running would
        // say "connected" for a link that is gone.
        LinkService.stop(this)
        usbFunctions.dispose()
        super.onDestroy()
    }
}
