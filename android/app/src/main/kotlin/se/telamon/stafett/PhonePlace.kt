package se.telamon.stafett

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.WindowManager
import io.flutter.plugin.common.MethodChannel

/**
 * Where the phone is now, for an alarm (lib/src/app/alarm.dart). Only while the app asks: nothing
 * runs by itself, nothing is kept. A place that is old or rough is not given at all, since a wrong
 * place sends help the wrong way.
 */
class PhonePlace(private val activity: Activity) {
    companion object {
        const val REQUEST = 4711
        private const val FRESH_MILLIS = 60_000L
        private const val GOOD_METRES = 100f
    }

    private val main = Handler(Looper.getMainLooper())
    private var asked: MethodChannel.Result? = null
    private var askedExact = false
    private var search: (() -> Unit)? = null

    private fun has(permission: String) = activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    /** Whether Android gives the exact place, or with [exact] false at least a rough one. */
    fun allowed(exact: Boolean) =
        has(Manifest.permission.ACCESS_FINE_LOCATION) || (!exact && has(Manifest.permission.ACCESS_COARSE_LOCATION))

    /** Android's own question. The exact place is always asked for together with the rough one. */
    fun ask(exact: Boolean, result: MethodChannel.Result) {
        if (allowed(exact)) return result.success(true)
        if (asked != null) return result.success(false)
        asked = result
        askedExact = exact
        val wanted = if (exact) {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        } else {
            arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION)
        }
        activity.requestPermissions(wanted, REQUEST)
    }

    fun answered() {
        asked?.success(allowed(askedExact))
        asked = null
    }

    private fun age(at: Location) = (SystemClock.elapsedRealtimeNanos() - at.elapsedRealtimeNanos) / 1_000_000

    private fun words(at: Location) = listOf(at.latitude, at.longitude, age(at))

    private fun good(at: Location) =
        age(at) <= FRESH_MILLIS && at.hasAccuracy() && at.accuracy <= GOOD_METRES

    /** The place as [latitude, longitude, age in ms], as soon as there is a good one; null after [limit] ms or [stop]. */
    fun now(limit: Long, result: MethodChannel.Result) {
        search?.invoke()
        val manager = activity.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (manager == null || !allowed(exact = true)) return result.success(null)
        // Android gives an app no place once the screen is off. It stays on until [stop], which the
        // Dart side calls at the end of every alarm.
        activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        try {
            val providers = manager.getProviders(true).filter { it != LocationManager.PASSIVE_PROVIDER }
            val known = providers.mapNotNull { manager.getLastKnownLocation(it) }.filter(::good).minByOrNull { it.accuracy }
            if (known != null) return result.success(words(known))
            if (providers.isEmpty()) return result.success(null)
            var over = false
            lateinit var listener: LocationListener
            lateinit var end: Runnable
            fun finish(at: Location?) {
                if (over) return
                over = true
                search = null
                main.removeCallbacks(end)
                manager.removeUpdates(listener)
                result.success(at?.let(::words))
            }
            end = Runnable { finish(null) }
            // Every method is written out: before Android 11 the interface has no bodies of its own.
            listener = object : LocationListener {
                override fun onLocationChanged(location: Location) {
                    if (good(location)) finish(location)
                }
                override fun onProviderEnabled(provider: String) {}
                override fun onProviderDisabled(provider: String) {}
                @Deprecated("Called before Android 10 only")
                override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
            }
            search = { finish(null) }
            main.postDelayed(end, limit)
            for (provider in providers) manager.requestLocationUpdates(provider, 1000L, 0f, listener, Looper.getMainLooper())
        } catch (e: RuntimeException) {
            // Taken back just now (SecurityException), or a provider that is gone.
            val running = search
            if (running != null) running() else result.success(null)
        }
    }

    fun stop() {
        search?.invoke()
        activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }
}
