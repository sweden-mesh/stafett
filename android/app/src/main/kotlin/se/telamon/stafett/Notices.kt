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
 * names of the two channels. A tap on a message's notification is handed back as the text the
 * Dart side gave it.
 */
class Notices(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private companion object {
        const val SERVICE_CHANNEL = "link"
        const val MESSAGES_CHANNEL = "messages"
        const val MESSAGE_ID = 2
        const val OPEN_SCHEME = "stafett-open"
    }

    private val channel = MethodChannel(messenger, "stafett/notices")
    private val manager = activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private val disconnect: () -> Unit = { channel.invokeMethod("disconnect", null) }

    /** What the tap that started the app carried, until the Dart side has asked for it. */
    private var launch: String? = carried(activity.intent)

    init {
        channel.setMethodCallHandler(this)
        LinkService.onDisconnect = disconnect
    }

    /**
     * The screen is gone: ends the service, unless a newer screen has taken it over. Android may
     * start the new one before it ends the old one.
     */
    fun close() {
        if (LinkService.onDisconnect !== disconnect) return
        LinkService.onDisconnect = null
        LinkService.stop(activity)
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
                val notice = builder(call, SERVICE_CHANNEL, NotificationManager.IMPORTANCE_LOW)
                    .setOngoing(true)
                    .setOnlyAlertOnce(true)
                    .setShowWhen(false)
                    // Not on the lock screen: it is no news.
                    .setVisibility(Notification.VISIBILITY_SECRET)
                    .setCategory(Notification.CATEGORY_SERVICE)
                    .setContentIntent(opens(null))
                call.argument<String>("button")?.let { notice.addAction(Notification.Action.Builder(null, it, disconnects()).build()) }
                result.success(LinkService.show(activity, notice.build()))
            }
            "serviceStop" -> {
                // An older screen that is on its way out does not end a newer screen's service.
                if (LinkService.onDisconnect === disconnect) LinkService.stop(activity)
                result.success(null)
            }
            "show" -> {
                val words = call.argument<String>("text")
                val notice = builder(call, MESSAGES_CHANNEL, NotificationManager.IMPORTANCE_DEFAULT)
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
            manager.createNotificationChannel(made)
            Notification.Builder(activity, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(activity).setPriority(
                if (importance == NotificationManager.IMPORTANCE_LOW) Notification.PRIORITY_LOW else Notification.PRIORITY_DEFAULT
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
            // As the launcher does it: the app comes to the front as it is.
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
