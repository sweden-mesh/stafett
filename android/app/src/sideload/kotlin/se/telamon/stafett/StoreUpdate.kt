package se.telamon.stafett

import android.app.Activity
import io.flutter.plugin.common.BinaryMessenger

/** The sideloaded build updates itself from GitHub: no store is asked. The Play build has its own. */
@Suppress("UNUSED_PARAMETER")
class StoreUpdate(activity: Activity, messenger: BinaryMessenger) {
    fun close() {}
}
