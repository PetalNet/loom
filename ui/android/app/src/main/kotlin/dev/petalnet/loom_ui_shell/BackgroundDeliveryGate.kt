package dev.petalnet.loom_ui_shell

import android.util.AtomicFile
import java.io.File

// Only the UI process writes. The OpenBubbles worker and both connections read
// the presence of this marker directly, without process-local preference caches.
// Never rewrite an existing marker, so even legacy AtomicFile backups cannot
// briefly expose an enabled state during a repeated disable request.
internal class BackgroundDeliveryGate(private val directory: File) {
    private val marker = File(directory, "background-delivery-disabled")
    fun enabled() = directory.isDirectory && directory.canRead() && !marker.exists()

    fun setEnabled(value: Boolean): Boolean {
        if (!directory.isDirectory || !directory.canRead()) return false
        if (enabled() == value) return true
        val file = AtomicFile(marker)
        if (value) {
            file.delete()
        } else {
            val stream = file.startWrite()
            try {
                stream.write(1)
                file.finishWrite(stream)
            } catch (failure: Exception) {
                file.failWrite(stream)
                throw failure
            }
        }
        return enabled() == value
    }
}
