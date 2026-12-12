package se.telamon.stafett

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.telephony.TelephonyManager
import com.meshcore.meshcore_open.MeshcoreUsbFunctions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private fun lastPosition(): List<Double>? {
        val allowed = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (!allowed) return null
        val manager = getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return null
        return try {
            manager.getProviders(true)
                .mapNotNull { manager.getLastKnownLocation(it) }
                .maxByOrNull { it.time }
                ?.let { listOf(it.latitude, it.longitude) }
        } catch (e: SecurityException) {
            null
        }
    }

    // The USB bridge is upstream's file, kept unchanged in its own package.
    private val usbFunctions by lazy { MeshcoreUsbFunctions(this) }
    private var notices: Notices? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        usbFunctions.configureFlutterEngine(flutterEngine)
        notices = Notices(this, flutterEngine.dartExecutor.binaryMessenger)
        // The phone's Bluetooth settings, where an old pairing is removed, and the Android version,
        // which decides what the search for radios needs permission for. And the two ways out of the
        // app: a text handed to the share sheet, and a link handed to the browser. The app itself has
        // no permission to use the network, and sends nothing.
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
                    // Which country the phone is in: the mobile network's country (where it is now) and
                    // the SIM's (its home). Neither needs a permission. Empty when the phone has none.
                    "phoneCountry" -> {
                        val phone = getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
                        result.success(
                            mapOf(
                                "network" to phone?.networkCountryIso.orEmpty(),
                                "sim" to phone?.simCountryIso.orEmpty(),
                            )
                        )
                    }
                    // The last position Android knows, for the country only, when coarse location is
                    // allowed; null otherwise. Nothing is asked of the GPS and nothing is kept.
                    "lastPosition" -> result.success(lastPosition())
                    // For a problem report: the app's version, the Android version, the phone's model.
                    "about" -> result.success(
                        mapOf(
                            "app" to appVersion(),
                            "android" to "${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
                            "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
                        )
                    )
                    // A text the person has read, to the app they pick. With an address, to a mail
                    // app with it filled in; a phone without one gets the share sheet.
                    "share" -> {
                        val text = call.argument<String>("text").orEmpty()
                        val subject = call.argument<String>("subject").orEmpty()
                        val email = call.argument<String>("email").orEmpty()
                        val mail = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:"))
                            .putExtra(Intent.EXTRA_EMAIL, arrayOf(email))
                            .putExtra(Intent.EXTRA_SUBJECT, subject)
                            .putExtra(Intent.EXTRA_TEXT, text)
                        val send = Intent(Intent.ACTION_SEND)
                            .setType("text/plain")
                            .putExtra(Intent.EXTRA_SUBJECT, subject)
                            .putExtra(Intent.EXTRA_TEXT, text)
                        result.success((email.isNotEmpty() && started(mail)) || started(Intent.createChooser(send, null)))
                    }
                    // A web page, in the phone's browser. Only https, and only what the Dart side gives.
                    "openLink" -> {
                        val link = Uri.parse(call.argument<String>("link").orEmpty())
                        result.success(link.scheme == "https" && started(Intent(Intent.ACTION_VIEW, link)))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun appVersion(): String = try {
        val info = packageManager.getPackageInfo(packageName, 0)
        @Suppress("DEPRECATION")
        val build = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()
        "${info.versionName} ($build)"
    } catch (e: Exception) {
        ""
    }

    /** True when the phone had an app for it. */
    private fun started(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (e: ActivityNotFoundException) {
        false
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
