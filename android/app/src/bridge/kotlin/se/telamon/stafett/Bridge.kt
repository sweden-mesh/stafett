package se.telamon.stafett

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** The GPS bridge's screen (lib/bridge/main.dart). In the bridge's build only. */
class BridgeActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stafett/bridge").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    BridgeService.owner = this
                    startService(Intent(this, BridgeService::class.java))
                    result.success(null)
                }
                "stop" -> {
                    end()
                    result.success(null)
                }
                "look" -> result.success(mapOf("elapsed" to SystemClock.elapsedRealtime(), "fix" to BridgeService.fix))
                else -> result.notImplemented()
            }
        }
    }

    /** Android may start a new screen before it ends the old one: then the service is the new one's. */
    private fun end() {
        if (BridgeService.owner !== this) return
        BridgeService.owner = null
        stopService(Intent(this, BridgeService::class.java))
    }

    override fun onDestroy() {
        end()
        super.onDestroy()
    }
}

/**
 * Keeps the process and the processor awake with the screen off, and holds the phone's newest GPS fix.
 * Started while the screen is shown: Android then lets it go on reading the place without the screen.
 */
class BridgeService : Service() {
    companion object {
        /** The screen that last started it. */
        var owner: BridgeActivity? = null

        /** In the words of the server's format. */
        @Volatile
        var fix: Map<String, Double>? = null
            private set
    }

    private var awake: PowerManager.WakeLock? = null

    // Every method is written out: before Android 11 the interface has no bodies of its own.
    private val listener = object : LocationListener {
        override fun onLocationChanged(location: Location) {
            fix = words(location)
        }
        override fun onProviderEnabled(provider: String) {}
        override fun onProviderDisabled(provider: String) {}
        @Deprecated("Called before Android 10 only")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    }

    private fun words(at: Location): Map<String, Double> {
        val said = mutableMapOf(
            // The GPS's own time, as in the radio's answer. The phone's clock can be off by half a second,
            // which is 12 m at 90 km/h.
            "t" to at.time / 1000.0,
            "lat" to at.latitude,
            "lon" to at.longitude,
        )
        if (at.hasAccuracy()) said["acc"] = at.accuracy.toDouble()
        // Over the sea, as the radio's. Location.altitude is over the ellipsoid and is not sent.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && at.hasMslAltitude()) {
            said["alt_sea"] = at.mslAltitudeMeters
            if (at.hasMslAltitudeAccuracy()) said["alt_acc"] = at.mslAltitudeAccuracyMeters.toDouble()
        }
        if (at.hasSpeed()) said["kmh"] = at.speed * 3.6
        if (at.hasBearing()) said["course"] = at.bearing.toDouble()
        return said
    }

    override fun onBind(intent: Intent?): IBinder? = null

    @SuppressLint("MissingPermission", "WakelockTimeout")
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (awake != null) return START_NOT_STICKY
        try {
            val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.createNotificationChannel(NotificationChannel("bridge", "GPS bridge", NotificationManager.IMPORTANCE_LOW))
                Notification.Builder(this, "bridge")
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            val notice = builder.setSmallIcon(android.R.drawable.ic_menu_mylocation).setContentTitle("GPS bridge is measuring").setOngoing(true).build()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(1, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            } else {
                startForeground(1, notice)
            }
            (getSystemService(Context.LOCATION_SERVICE) as LocationManager)
                .requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, listener, Looper.getMainLooper())
            awake = (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "stafett:bridge").apply { acquire() }
        } catch (e: RuntimeException) {
            // A permission is missing or was taken back, or the phone has no GPS.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        (getSystemService(Context.LOCATION_SERVICE) as LocationManager).removeUpdates(listener)
        awake?.release()
        fix = null
        super.onDestroy()
    }
}
