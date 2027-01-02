package dev.petalnet.loom_ui_shell

import java.io.ByteArrayOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

fun main() {
    val path = "lib/arm64-v8a/librust_lib_bluebubbles.so"
    val engine = "fixture".toByteArray()
    fun zip(vararg files: Pair<String, ByteArray>): ByteArray {
        val bytes = ByteArrayOutputStream()
        ZipOutputStream(bytes).use { out ->
            for ((name, data) in files) {
                out.putNextEntry(ZipEntry(name))
                out.write(data)
                out.closeEntry()
            }
        }
        return bytes.toByteArray()
    }
    fun read(bytes: ByteArray) {
        var calls = 0
        EngineArchive.read(bytes.inputStream()) {
            calls++
            require(it.readBytes().contentEquals(engine))
        }
        check(calls == 1)
    }
    fun reject(code: String, bytes: ByteArray) {
        try {
            read(bytes)
            error("Accepted $code")
        } catch (problem: ImportProblem) {
            check(problem.code == code) { problem.code }
        }
    }
    val base = zip("AndroidManifest.xml" to engine)
    val split = zip(path to engine)
    read(engine)
    read(split)
    read(zip("base.apk" to base, "split_config.arm64_v8a.apk" to split, "extra.apk" to base))
    reject("missing_arm64_split", base)
    reject("wrong_version", zip(path to byteArrayOf(1)))
    reject("wrong_engine", zip("unrelated.so" to engine))
    reject("unsafe_archive", zip("one.apk" to split, "two.apk" to split))
    reject("unsafe_archive", zip("nested.apk" to zip("again.apk" to split)))
    reject("unsafe_archive", zip(path to engine, "../escape" to engine))
    reject("unsafe_archive", zip("bad.apk" to engine))
    reject("unsafe_archive", split.copyOf(20))
}
