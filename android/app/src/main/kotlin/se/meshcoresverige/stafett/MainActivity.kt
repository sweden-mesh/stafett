package se.meshcoresverige.stafett

import android.content.Intent
import android.provider.Settings
import com.meshcore.meshcore_open.MeshcoreUsbFunctions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // The USB bridge is upstream's file, kept unchanged in its own package.
    private val usbFunctions by lazy { MeshcoreUsbFunctions(this) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        usbFunctions.configureFlutterEngine(flutterEngine)
        // The phone's Bluetooth settings, where an old pairing is removed.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stafett/phone")
            .setMethodCallHandler { call, result ->
                if (call.method == "openBluetoothSettings") {
                    startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        usbFunctions.dispose()
        super.onDestroy()
    }
}
