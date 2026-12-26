package se.telamon.stafett

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Android's side of the notifications and of the foreground service. It decides nothing: which
 * notification, when, and every word of it come from the Dart side (PhoneNotifier), down to the
 * names of the three channels. A tap on a message's notification is handed back as the text the
 * Dart side gave it.
 */
class Notices(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private companion object {
        const val SERVICE_CHANNEL = "link"
        const val MESSAGES_CHANNEL = "messages"
        const val ALARMS_CHANNEL = "alarms"
        const val MESSAGE_ID = 2
        const val OPEN_SCHEME = "stafett-open"

        /** The screens that want the service, the last that asked last. There is one (`singleTask`), and two while Android changes it for a new one. */
        val wanting = mutableListOf<Notices>()

        /**
         * One of them owns it: the last that is connected, or else the last that asked. Its
         * notification is shown. The button in it lets the radio go in every screen that is
         * connected. With none left the service ends. True when it ran already.
         */
        fun settle(context: Context): Boolean {
            val owner = wanting.lastOrNull { it.connected } ?: wanting.lastOrNull()
            LinkService.onDisconnect = owner?.let { { wanting.filter { it.connected || it === owner }.forEach { it.disconnect() } } }
            owner?.notice?.let { return LinkService.show(context, it) }
            LinkService.stop(context)
            return false
        }
    }

    private val channel = MethodChannel(messenger, "stafett/notices")
    private val manager = activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private val disconnect: () -> Unit = { channel.invokeMethod("disconnect", null) }

    /** What the tap that started the app carried, until the Dart side has asked for it. */
    private var launch: String? = carried(activity.intent)

    /** What this screen last asked the service to show, and whether it was connected then. */
    private var notice: Notification? = null
    private var connected = false
    private var closed = false

    init {
        channel.setMethodCallHandler(this)
    }

    /**
     * The screen is gone: the service goes over to another that wants it, or ends. Android may start
     * a new screen before it ends the old one.
     */
    fun close() {
        closed = true
        wanting.remove(this)
        settle(activity.applicationContext)
    }

    /** A tap on a notification while the app was running. */
    fun onNewIntent(intent: Intent) {
        carried(intent)?.let { channel.invokeMethod("opened", it) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "launch" -> {
                result.success(launch)
                launch = null
            }
            "serviceStart" -> {
                if (closed) {   // a call that was still in the queue
                    result.success(false)
                    return
                }
                val button = call.argument<String>("button")
                val next = builder(call, SERVICE_CHANNEL, NotificationManager.IMPORTANCE_LOW)
                    .setOngoing(true)
                    .setOnlyAlertOnce(true)
                    .setShowWhen(false)
                    // Not on the lock screen: it is no news.
                    .setVisibility(Notification.VISIBILITY_SECRET)
                    .setCategory(Notification.CATEGORY_SERVICE)
                    .setContentIntent(opens(null))
                button?.let { next.addAction(Notification.Action.Builder(null, it, disconnects()).build()) }
                notice = next.build()
                connected = button != null
                wanting.remove(this)
                wanting.add(this)
                result.success(settle(activity.applicationContext))
            }
            "serviceStop" -> {
                wanting.remove(this)
                settle(activity.applicationContext)
                result.success(null)
            }
            "show" -> {
                val words = call.argument<String>("text")
                // High importance is what lets a notification pop up over what is on the screen.
                val alarm = call.argument<Boolean>("alarm") ?: false
                val notice = (if (alarm) builder(call, ALARMS_CHANNEL, NotificationManager.IMPORTANCE_HIGH)
                    else builder(call, MESSAGES_CHANNEL, NotificationManager.IMPORTANCE_DEFAULT))
                    .setStyle(Notification.BigTextStyle().bigText(words))
                    .setSubText(call.argument<String>("countWords"))
                    .setNumber(call.argument<Int>("count") ?: 1)
                    .setOnlyAlertOnce(call.argument<Boolean>("quiet") ?: false)
                    .setAutoCancel(true)
                    .setCategory(Notification.CATEGORY_MESSAGE)
                    .setContentIntent(opens(call.argument<String>("open")))
                    .build()
                manager.notify(call.argument<String>("tag"), MESSAGE_ID, notice)
                result.success(null)
            }
            "cancel" -> {
                manager.cancel(call.argument<String>("tag"), MESSAGE_ID)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** A notification with the call's two lines, on a channel that is made if it is not there. */
    private fun builder(call: MethodCall, channelId: String, importance: Int): Notification.Builder {
        val made = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val made = NotificationChannel(channelId, call.argument<String>("channelName"), importance)
            made.description = call.argument<String>("channelAbout")
            if (importance == NotificationManager.IMPORTANCE_LOW) {
                // The notice of the service is as quiet as Android lets one be: no sound (low is the
                // lowest a foreground service may have), no dot on the app's icon, not on the lock screen.
                made.setShowBadge(false)
                made.lockscreenVisibility = Notification.VISIBILITY_SECRET
            }
            if (importance == NotificationManager.IMPORTANCE_HIGH) made.enableVibration(true)
            manager.createNotificationChannel(made)
            Notification.Builder(activity, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(activity).setPriority(
                when (importance) {
                    NotificationManager.IMPORTANCE_LOW -> Notification.PRIORITY_LOW
                    NotificationManager.IMPORTANCE_HIGH -> Notification.PRIORITY_HIGH
                    else -> Notification.PRIORITY_DEFAULT
                }
            ).setDefaults(if (importance == NotificationManager.IMPORTANCE_LOW) 0 else Notification.DEFAULT_ALL)
        }
        return made
            .setSmallIcon(R.drawable.ic_stat_stafett)
            .setContentTitle(call.argument<String>("title"))
            .setContentText(call.argument<String>("text"))
    }

    /** Opens the app, carrying [open] when there is something to open in it. */
    private fun opens(open: String?): PendingIntent {
        val intent = Intent(activity, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (open == null) {
            // As the launcher does it: the app comes to the front. What Android had over it, a question, is closed.
            intent.setAction(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        } else {
            intent.setData(Uri.fromParts(OPEN_SCHEME, open, null))
        }
        return PendingIntent.getActivity(activity, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    /** Tells the running service, and through it the Dart side, to let the radio go. Opens nothing. */
    private fun disconnects(): PendingIntent = PendingIntent.getService(
        activity, 0, Intent(activity, LinkService::class.java).setAction(LinkService.DISCONNECT), PendingIntent.FLAG_IMMUTABLE
    )

    private fun carried(intent: Intent?): String? =
        intent?.data?.takeIf { it.scheme == OPEN_SCHEME }?.schemeSpecificPart
}
