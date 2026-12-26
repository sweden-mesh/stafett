package se.telamon.stafett

import android.Manifest
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.telephony.TelephonyManager
import com.meshcore.meshcore_open.MeshcoreUsbFunctions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        /** The action of the intent Android's installer answers with. */
        private const val INSTALL_STATUS = "se.telamon.stafett.INSTALL_STATUS"
    }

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
    private var store: StoreUpdate? = null
    private val place by lazy { PhonePlace(this) }

    private var permissions: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Android builds an ended screen again, and opens an ended app from the recent apps, with the
        // tap or the link that opened it last time. That one was taken then.
        if (savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) {
            intent = Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN)
        }
        super.onCreate(savedInstanceState)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PhonePlace.REQUEST) place.answered()
        // The question went away without an answer, as when a notice was tapped over it. The permission
        // package says nothing then, and the app would wait for ever.
        else if (grantResults.isEmpty()) this.permissions?.invokeMethod("interrupted", null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        usbFunctions.configureFlutterEngine(flutterEngine)
        notices = Notices(this, flutterEngine.dartExecutor.binaryMessenger)
        store = StoreUpdate(this, flutterEngine.dartExecutor.binaryMessenger)
        permissions = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stafett/permissions")
        // A repeater's admin password, when its owner asks Stafett to remember it: keystore-sealed.
        Secrets(this, flutterEngine.dartExecutor.binaryMessenger)
        // The phone's Bluetooth settings, where an old pairing is removed, and the Android version,
        // which decides what the search for radios needs permission for. And the two ways out of the
        // app: a text handed to the share sheet, and a link handed to the browser. And a newer beta
        // handed to Android's installer. The sideloaded build may use the network only to read the
        // releases on GitHub and fetch one (see build.gradle.kts); a Play build has no such permission.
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
                    // The last position Android knows, for the country and the radio check's county, when
                    // coarse location is allowed; null otherwise. Nothing is asked of the GPS and nothing is kept.
                    "lastPosition" -> result.success(lastPosition())
                    // The exact place, for an alarm: see PhonePlace.
                    "placeAllowed" -> result.success(place.allowed(call.argument<Boolean>("exact") ?: true))
                    "askPlace" -> place.ask(call.argument<Boolean>("exact") ?: true, result)
                    "placeNow" -> place.now(call.argument<Number>("limit")?.toLong() ?: 0L, result)
                    "placeStop" -> {
                        place.stop()
                        result.success(null)
                    }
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
                    // An empty folder for a newer beta's APK: what an earlier update left is deleted.
                    "updateFolder" -> {
                        val folder = updateFolder()
                        folder.listFiles()?.forEach { it.delete() }
                        result.success(folder.absolutePath)
                    }
                    // A checked APK in that folder, to Android's installer: "started", "allow" or "failed".
                    "installUpdate" -> result.success(installUpdate(call.argument<String>("path").orEmpty()))
                    // False in the Play build, whose manifest leaves REQUEST_INSTALL_PACKAGES out: Play updates it.
                    "canInstallUpdate" -> result.success(asksToInstall())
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

    private fun asksToInstall(): Boolean = try {
        @Suppress("DEPRECATION")
        val info = packageManager.getPackageInfo(packageName, PackageManager.GET_PERMISSIONS)
        info.requestedPermissions?.contains(Manifest.permission.REQUEST_INSTALL_PACKAGES) == true
    } catch (e: Exception) {
        false
    }

    private fun updateFolder(): File = File(cacheDir, "updates").apply { mkdirs() }

    /**
     * Hands the APK at [path] to Android's installer, which asks the person before it installs. The
     * first time Android also wants Stafett allowed to install apps: its screen is opened for that, and
     * the answer is "allow". Needs REQUEST_INSTALL_PACKAGES, which only the sideloaded build has.
     */
    private fun installUpdate(path: String): String {
        val file = File(path)
        if (!file.isFile || file.parentFile?.canonicalPath != updateFolder().canonicalPath) return "failed"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            val allow = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
            return if (started(allow)) "allow" else "failed"
        }
        return try {
            val installer = packageManager.packageInstaller
            val id = installer.createSession(PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL))
            installer.openSession(id).use { session ->
                file.inputStream().use { input ->
                    session.openWrite("stafett.apk", 0, file.length()).use { output ->
                        input.copyTo(output)
                        session.fsync(output)
                    }
                }
                // Android says how it went to this screen (onNewIntent); it fills the intent in, so it
                // has to be mutable.
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
                val back = Intent(this, MainActivity::class.java).setAction(INSTALL_STATUS)
                session.commit(PendingIntent.getActivity(this, id, back, flags).intentSender)
            }
            "started"
        } catch (e: Exception) {
            "failed"
        }
    }

    /** Android's installer needs the person's yes: its question is shown. */
    private fun installStatus(intent: Intent) {
        if (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE) != PackageInstaller.STATUS_PENDING_USER_ACTION) return
        val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_INTENT)
        }
        confirm?.let { started(it) }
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
        if (intent.action == INSTALL_STATUS) {
            installStatus(intent)
            return
        }
        notices?.onNewIntent(intent)
    }

    override fun onDestroy() {
        // The Dart side ends with this screen, and the link with it: a service left running would
        // say "connected" for a link that is gone.
        place.stop()
        store?.close()
        notices?.close()
        usbFunctions.dispose()
        super.onDestroy()
    }
}
