package se.telamon.stafett

import android.app.Activity
import com.google.android.play.core.appupdate.AppUpdateInfo
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.InstallStateUpdatedListener
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.InstallStatus
import com.google.android.play.core.install.model.UpdateAvailability
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Google Play's update inside the app, the flexible kind: Play asks the person, fetches the newer
 * build while the app is in use, and installs it when the app says so. The Dart side is PhonePlay.
 *
 *  - "newer": {code, fetched}, or null for none and when Play does not answer;
 *  - "fetch": "fetched", "declined" or "failed", with "progress" [bytes so far, bytes in all] sent
 *    the other way meanwhile;
 *  - "restart": installs what was fetched, which restarts the app; false when Play could not.
 */
class StoreUpdate(private val activity: Activity, messenger: BinaryMessenger) {
    private val manager = AppUpdateManagerFactory.create(activity)
    private val channel = MethodChannel(messenger, "stafett/play")
    private var listener: InstallStateUpdatedListener? = null
    private var asked: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "newer" -> manager.appUpdateInfo
                    .addOnSuccessListener { result.success(newer(it)) }
                    .addOnFailureListener { result.success(null) }
                "fetch" -> fetch(result)
                "restart" -> manager.completeUpdate()
                    .addOnSuccessListener { result.success(true) }
                    .addOnFailureListener { result.success(false) }
                else -> result.notImplemented()
            }
        }
    }

    private fun newer(info: AppUpdateInfo): Map<String, Any>? {
        val fetched = info.installStatus() == InstallStatus.DOWNLOADED
        val offered = info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE &&
            info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE)
        if (!fetched && !offered) return null
        return mapOf("code" to info.availableVersionCode(), "fetched" to fetched)
    }

    private fun fetch(result: MethodChannel.Result) {
        answer("failed") // An earlier press that never got its answer.
        asked = result
        manager.appUpdateInfo.addOnFailureListener { answer("failed") }.addOnSuccessListener { info ->
            if (asked !== result) return@addOnSuccessListener
            if (info.installStatus() == InstallStatus.DOWNLOADED) {
                answer("fetched")
                return@addOnSuccessListener
            }
            listen()
            // Being fetched since before the app was closed: nothing to ask, only to wait for.
            if (info.installStatus() == InstallStatus.DOWNLOADING || info.installStatus() == InstallStatus.PENDING) return@addOnSuccessListener
            try {
                manager.startUpdateFlow(info, activity, AppUpdateOptions.newBuilder(AppUpdateType.FLEXIBLE).build())
                    .addOnFailureListener { answer("failed") }
                    .addOnSuccessListener { code ->
                        // Yes: the listener hears the rest.
                        if (code == Activity.RESULT_CANCELED) answer("declined") else if (code != Activity.RESULT_OK) answer("failed")
                    }
            } catch (e: Exception) {
                answer("failed")
            }
        }
    }

    private fun listen() {
        val heard = InstallStateUpdatedListener { state ->
            when (state.installStatus()) {
                InstallStatus.DOWNLOADING ->
                    channel.invokeMethod("progress", listOf(state.bytesDownloaded(), state.totalBytesToDownload()))
                InstallStatus.DOWNLOADED -> answer("fetched")
                InstallStatus.CANCELED -> answer("declined")
                InstallStatus.FAILED -> answer("failed")
                else -> {}
            }
        }
        listener = heard
        manager.registerListener(heard)
    }

    /** Answers the press that waits, once, and stops listening. */
    private fun answer(how: String) {
        listener?.let { manager.unregisterListener(it) }
        listener = null
        val waiting = asked ?: return
        asked = null
        waiting.success(how)
    }

    fun close() {
        listener?.let { manager.unregisterListener(it) }
        listener = null
        asked = null
        channel.setMethodCallHandler(null)
    }
}
