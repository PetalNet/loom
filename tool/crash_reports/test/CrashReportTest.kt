package dev.petalnet.loom_ui_shell

private fun check(what: String, ok: Boolean) {
    if (!ok) throw AssertionError(what)
}

// All made up.
private val private = listOf(
    "@pat.quill:example.org",
    "!kitchenTable:example.org",
    "see you at seven",
    "syt_madeUpToken",
    "https://example.org",
    "Rowan",
)

fun main() {
    val cause = IllegalArgumentException(private.joinToString(" "))
    val error = IllegalStateException("Could not send to ${private[0]}", cause)
    val report = CrashReport.java(error, "0.1.1")
    val text = report.toString()
    private.forEach { check("$it in $text", !text.contains(it)) }
    check("no quill in $text", !text.contains("quill"))

    val causes = report.getJSONArray("causes")
    check("root cause first", causes.getJSONObject(0).getString("type") == "java.lang.IllegalArgumentException")
    check("then what wrapped it", causes.getJSONObject(1).getString("type") == "java.lang.IllegalStateException")
    val frames = causes.getJSONObject(1).getJSONArray("frames")
    val last = frames.getJSONObject(frames.length() - 1)
    check("failing call last: $last", last.getString("function").endsWith("CrashReportTestKt.main"))
    check("its file", last.getString("filename") == "CrashReportTest.kt")
    check("its line", last.getInt("lineno") > 0)

    val native = CrashReport.native(11, "0.1.1")
    check("signal", native.getInt("signal") == 11)
    check("process", report.getString("process") == "main")

    val files = java.nio.file.Files.createTempDirectory("faults").toFile()
    val spool = java.io.File(files, "faults")
    FaultSpool.keep(files, text)
    check("nothing kept while reports are off", !spool.exists())
    java.io.File(files, "reports_on").createNewFile()
    repeat(12) { FaultSpool.keep(files, text) }
    check("a few kept while on: ${spool.list()!!.size}", spool.list()!!.size == 10)
    check("whole files only", spool.list()!!.all { it.endsWith(".json") })
    java.io.File(files, "reports_on").delete()
    spool.listFiles()!!.first().delete()
    FaultSpool.keep(files, text)
    check("turned off again", spool.list()!!.size == 9)
    files.deleteRecursively()
    println("CrashReport: ok")
}
