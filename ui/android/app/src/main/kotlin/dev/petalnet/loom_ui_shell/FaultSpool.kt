package dev.petalnet.loom_ui_shell

import java.io.File

/**
 * Where a process that can't send error reports (#96) leaves them for the app
 * (lib/src/shared/fault_store.dart). The app keeps the marker file only while
 * reports are on, so every process hears a change at once.
 */
object FaultSpool {
    fun chosen(files: File) = File(files, "reports_on").exists()

    fun keep(files: File, record: String?) {
        if (record == null || record.length > 32768 || !chosen(files)) return
        val spool = File(files, "faults").apply { mkdirs() }
        if ((spool.list()?.size ?: 0) >= 10) return
        // Renamed once whole, so the app never reads half of one.
        val part = File(spool, "${System.nanoTime()}.part")
        part.writeText(record)
        part.renameTo(File(spool, "${part.nameWithoutExtension}.json"))
    }
}
