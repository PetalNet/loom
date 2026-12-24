package dev.petalnet.loom_ui_shell

import android.R.color
import android.app.Activity
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The colours Android 12 and later make from the wallpaper, for
 * lib/src/app/wallpaper.dart. "read" answers with them, or null on an older
 * phone, and "changed" brings the new ones when the system's change.
 */
class WallpaperPalette(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "dev.petalnet.loom/wallpaper")
    private var sent: IntArray? = null

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "read") result.success(read().also { sent = it })
            else result.notImplemented()
        }
    }

    /** Any configuration change: a new wallpaper palette comes as one. */
    fun refresh() {
        val now = read() ?: return
        if (now.contentEquals(sent)) return
        sent = now
        channel.invokeMethod("changed", now)
    }

    fun detach() = channel.setMethodCallHandler(null)

    private fun read(): IntArray? {
        if (Build.VERSION.SDK_INT < 31) return null
        return IntArray(TONES.size) { activity.getColor(TONES[it]) }
    }

    private companion object {
        /** Five palettes, each from its darkest tone (0) to white (100). */
        val TONES = intArrayOf(
            color.system_accent1_1000, color.system_accent1_900, color.system_accent1_800,
            color.system_accent1_700, color.system_accent1_600, color.system_accent1_500,
            color.system_accent1_400, color.system_accent1_300, color.system_accent1_200,
            color.system_accent1_100, color.system_accent1_50, color.system_accent1_10,
            color.system_accent1_0,
            color.system_accent2_1000, color.system_accent2_900, color.system_accent2_800,
            color.system_accent2_700, color.system_accent2_600, color.system_accent2_500,
            color.system_accent2_400, color.system_accent2_300, color.system_accent2_200,
            color.system_accent2_100, color.system_accent2_50, color.system_accent2_10,
            color.system_accent2_0,
            color.system_accent3_1000, color.system_accent3_900, color.system_accent3_800,
            color.system_accent3_700, color.system_accent3_600, color.system_accent3_500,
            color.system_accent3_400, color.system_accent3_300, color.system_accent3_200,
            color.system_accent3_100, color.system_accent3_50, color.system_accent3_10,
            color.system_accent3_0,
            color.system_neutral1_1000, color.system_neutral1_900, color.system_neutral1_800,
            color.system_neutral1_700, color.system_neutral1_600, color.system_neutral1_500,
            color.system_neutral1_400, color.system_neutral1_300, color.system_neutral1_200,
            color.system_neutral1_100, color.system_neutral1_50, color.system_neutral1_10,
            color.system_neutral1_0,
            color.system_neutral2_1000, color.system_neutral2_900, color.system_neutral2_800,
            color.system_neutral2_700, color.system_neutral2_600, color.system_neutral2_500,
            color.system_neutral2_400, color.system_neutral2_300, color.system_neutral2_200,
            color.system_neutral2_100, color.system_neutral2_50, color.system_neutral2_10,
            color.system_neutral2_0,
        )
    }
}
