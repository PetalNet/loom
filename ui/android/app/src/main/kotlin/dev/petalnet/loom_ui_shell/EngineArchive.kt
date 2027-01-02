package dev.petalnet.loom_ui_shell

import java.io.BufferedInputStream
import java.io.EOFException
import java.io.FilterInputStream
import java.io.InputStream
import java.util.zip.ZipException
import java.util.zip.ZipInputStream

internal class ImportProblem(val code: String) : Exception(code)

/** Stream one pinned engine to the verifier. No entry name becomes a filesystem path. */
internal object EngineArchive {
    private const val ENGINE = "lib/arm64-v8a/librust_lib_bluebubbles.so"
    private const val LIMIT = 512L * 1024 * 1024

    private fun safe(condition: Boolean) {
        if (!condition) throw ImportProblem("unsafe_archive")
    }

    // Charge compressed input and every layer of expansion, including skipped files.
    private class Budget {
        var entries = 0
        var remaining = LIMIT
        var apk = false
        var found = false
        val buffer = ByteArray(65536)

        fun counted(stream: InputStream) = object : FilterInputStream(stream) {
            override fun read(): Int = super.read().also {
                if (it >= 0) safe(--remaining >= 0)
            }
            override fun read(b: ByteArray, off: Int, len: Int): Int =
                super.read(b, off, len).also {
                    if (it > 0) {
                        remaining -= it
                        safe(remaining >= 0)
                    }
                }
            // Nested ZipInputStream owns its inflater, never the surrounding archive.
            override fun close() = Unit
        }
    }

    fun read(input: InputStream, verify: (InputStream) -> Unit) {
        val budget = Budget()
        val source = BufferedInputStream(budget.counted(input))
        if (!zip(source)) return verify(source)
        try {
            scan(source, budget, false, verify)
        } catch (_: ZipException) {
            throw ImportProblem("unsafe_archive")
        } catch (_: EOFException) {
            throw ImportProblem("unsafe_archive")
        }
        if (!budget.found) throw ImportProblem(if (budget.apk) "missing_arm64_split" else "wrong_engine")
    }

    private fun zip(input: BufferedInputStream): Boolean {
        input.mark(4)
        val matches = input.read() == 80 && input.read() == 75 && input.read() == 3 && input.read() == 4
        input.reset()
        return matches
    }

    private fun scan(source: InputStream, budget: Budget, nested: Boolean, verify: (InputStream) -> Unit) {
        ZipInputStream(source).use { archive ->
            val entry = budget.counted(archive)
            val before = budget.entries
            while (true) {
                val name = archive.nextEntry?.name ?: break
                safe(++budget.entries <= 16384 && name.length <= 1024)
                safe(!name.startsWith('/') && '\\' !in name && '\u0000' !in name && ".." !in name.split('/'))
                when {
                    name == ENGINE -> {
                        safe(!budget.found)
                        budget.found = true
                        try {
                            verify(entry)
                        } catch (_: IllegalArgumentException) {
                            throw ImportProblem("wrong_version")
                        }
                    }
                    name.endsWith(".apk", ignoreCase = true) -> {
                        safe(!nested)
                        val split = BufferedInputStream(entry)
                        safe(zip(split))
                        scan(split, budget, true, verify)
                    }
                    name == "AndroidManifest.xml" || name.startsWith("lib/") -> budget.apk = true
                }
                // nextEntry implicitly drains otherwise, bypassing the expansion budget.
                while (entry.read(budget.buffer) != -1) { /* drain */ }
            }
            safe(budget.entries > before)
        }
    }
}
