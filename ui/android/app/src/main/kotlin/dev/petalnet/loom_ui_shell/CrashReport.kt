package dev.petalnet.loom_ui_shell

import org.json.JSONArray
import org.json.JSONObject

/**
 * What an opt-in error report (#96) keeps of a crash: each cause's class and
 * the classes, methods, files and lines it passed through. An exception's
 * message is never read, since it quotes whatever the code was handling.
 */
object CrashReport {
    fun java(error: Throwable, version: String, process: String = "main"): JSONObject {
        val causes = generateSequence(error) { it.cause }.take(4).toList()
        // Sentry's order: the root cause first, and each failing call last.
        return report(version, process, causes.reversed().map { cause ->
            val frames = cause.stackTrace.take(40).reversed().map {
                JSONObject()
                    .put("function", "${it.className}.${it.methodName}")
                    .put("filename", it.fileName ?: "")
                    .put("lineno", it.lineNumber)
            }
            JSONObject().put("type", cause.javaClass.name).put("frames", JSONArray(frames))
        })
    }

    /** A crash in native code, of which Android says only the signal. */
    fun native(signal: Int, version: String, process: String = "main"): JSONObject = report(
        version,
        process,
        listOf(JSONObject().put("type", "NativeCrash").put("frames", JSONArray())),
    ).put("signal", signal)

    private fun report(version: String, process: String, causes: List<JSONObject>) =
        JSONObject().put("version", version).put("process", process).put("causes", JSONArray(causes))
}
