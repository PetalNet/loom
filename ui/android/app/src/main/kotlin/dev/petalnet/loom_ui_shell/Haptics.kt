package dev.petalnet.loom_ui_shell

import android.content.Context
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.VibratorManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Plays the motor's own shapes in a row (ui/lib/src/shared/haptics.dart).
/// Each is its number, its strength and how many ms it waits. Answers false
/// where the motor lacks one of them.
object Haptics {
    fun listen(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "dev.petalnet.loom/haptics").setMethodCallHandler { call, result ->
            if (call.method == "play") {
                result.success(play(context, call.arguments as List<*>))
            } else {
                result.notImplemented()
            }
        }
    }

    private fun play(context: Context, parts: List<*>): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
        val motor = context.getSystemService(VibratorManager::class.java).defaultVibrator
        val steps = parts.map { part -> (part as List<*>).map { it as Number } }
        if (!motor.areAllPrimitivesSupported(*steps.map { it[0].toInt() }.toIntArray())) return false
        val whole = VibrationEffect.startComposition()
        for ((shape, strength, wait) in steps) {
            whole.addPrimitive(shape.toInt(), strength.toFloat().coerceIn(0f, 1f), wait.toInt())
        }
        // As touch feedback, so the phone's own touch setting applies.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            motor.vibrate(whole.compose(), VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH))
        } else {
            motor.vibrate(
                whole.compose(),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION).build(),
            )
        }
        return true
    }
}
