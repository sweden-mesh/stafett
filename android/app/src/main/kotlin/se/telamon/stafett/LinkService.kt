package se.telamon.stafett

import android.app.Notification
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * The foreground service that keeps the app's process, and with it the link to the radio, alive
 * while the screen is off. It does no work itself: the link lives in the Dart side of the app.
 *
 * It is started with startService, never startForegroundService: the app starts it only while it
 * is on the screen, and a start that Android refuses then ends quietly instead of as a crash.
 * It is not sticky and has no boot receiver: when the app's process ends, so does the service.
 */
class LinkService : Service() {
    companion object {
        const val NOTICE_ID = 1
        const val DISCONNECT = "se.telamon.stafett.DISCONNECT"

        /** The button in the notification was tapped. Set while the app's Dart side can be told. */
        var onDisconnect: (() -> Unit)? = null

        @Volatile
        private var running = false
        private var notice: Notification? = null

        /** Shows [next] as the service's notification. True when the service ran already. */
        fun show(context: Context, next: Notification): Boolean {
            notice = next
            if (running) {
                (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(NOTICE_ID, next)
                return true
            }
            try {
                context.startService(Intent(context, LinkService::class.java))
            } catch (e: IllegalStateException) {
                // The app is not on the screen: Android does not let it start a service now.
            }
            return false
        }

        fun stop(context: Context) {
            notice = null
            running = false
            context.stopService(Intent(context, LinkService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == DISCONNECT) onDisconnect?.invoke()
        val next = notice
        if (next == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTICE_ID, next, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
            } else {
                startForeground(NOTICE_ID, next)
            }
            running = true
        } catch (e: RuntimeException) {
            // Android 14 and newer refuse this kind of service until the app may use Bluetooth or
            // the USB radio. The app asks again when the link's state changes.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }
}
