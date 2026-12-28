package dev.petalnet.loom_ui_shell

import android.app.ActivityManager
import android.app.Application
import android.app.ApplicationExitInfo
import android.os.Build
import java.io.File
import org.json.JSONObject

/**
 * Writes down a crash for the next start to report (lib/src/shared/
 * error_reports.dart), only while error reports are on. Nothing is sent from
 * here, and Android's own crash handling still runs.
 */
class LoomApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        val earlier = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                if (reportsOn()) keep(CrashReport.java(error, version(), process()))
            } catch (_: Throwable) {
                // Nothing here may get in the way of the crash itself.
            }
            earlier?.uncaughtException(thread, error)
        }
        try {
            nativeCrash()
        } catch (_: Exception) {
            // Without the history there is just no report.
        }
    }

    /** A native crash kills the process before any code of ours can run. */
    private fun nativeCrash() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || getProcessName() != packageName) return
        val exit = getSystemService(ActivityManager::class.java)
            .getHistoricalProcessExitReasons(packageName, 0, 8)
            .firstOrNull { it.reason == ApplicationExitInfo.REASON_CRASH_NATIVE } ?: return
        val seen = getSharedPreferences("loom_crashes", MODE_PRIVATE)
        if (exit.timestamp <= seen.getLong("native", 0)) return
        seen.edit().putLong("native", exit.timestamp).apply()
        if (reportsOn()) keep(CrashReport.native(exit.status, version(), process(exit.processName)))
    }

    // Not the setting itself: the :openbubbles process would go on seeing the
    // value it first read.
    private fun reportsOn() = FaultSpool.chosen(filesDir)

    private fun version() = packageManager.getPackageInfo(packageName, 0).versionName ?: "dev"

    // "main", or what follows the colon, such as "openbubbles".
    private fun process(name: String = if (Build.VERSION.SDK_INT >= 28) getProcessName() else packageName) =
        name.substringAfter(':', "main")

    private fun keep(crash: JSONObject) = File(filesDir, "last_crash.json").writeText(crash.toString())
}
