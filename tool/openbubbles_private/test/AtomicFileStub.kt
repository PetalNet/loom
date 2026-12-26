package android.util

import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

/** Stands in for Android's class of the same name, which android.jar has no
 * code for: a new file takes the old one's place only once it is complete. */
class AtomicFile(val baseFile: File) {
    private val fresh = File(baseFile.path + ".new")

    fun openRead() = FileInputStream(baseFile)
    fun readFully() = baseFile.readBytes()
    fun startWrite() = FileOutputStream(fresh)
    fun failWrite(out: FileOutputStream) {
        out.close()
        fresh.delete()
    }
    fun finishWrite(out: FileOutputStream) {
        out.close()
        check(fresh.renameTo(baseFile))
    }
    fun delete() {
        baseFile.delete()
    }
}
