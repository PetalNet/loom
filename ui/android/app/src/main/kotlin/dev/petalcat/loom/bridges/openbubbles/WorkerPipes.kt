package dev.petalcat.loom.bridges.openbubbles

import android.os.Bundle
import android.os.Handler
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

internal object WorkerProtocol {
    const val HELLO = 1
    const val READY = 2
    const val REQUEST = 3
    const val RESPONSE = 4
    const val CORE = 5
    const val CORE_RESPONSE = 6
    const val STOP = 7
    const val STOPPED = 8
    const val TERMINATE = 9
    const val SESSION = "session"
    const val ID = "id"
    const val PIPE = "pipe"
    const val START = "start"
    const val CHANNEL = "dev.petalcat.loom/openbubbles_worker"
    fun control(what: Int, session: String, reply: Messenger? = null): Message =
        Message.obtain(null, what).apply {
            data = Bundle().apply { putString(SESSION, session) }
            replyTo = reply
        }
}

/** Separate bounded reader/writer pools avoid both readers waiting on queued writers. */
internal class WorkerPipes(private val main: Handler) {
    private class Transfer(val id: String, val fd: ParcelFileDescriptor) {
        fun close() { try { fd.close() } catch (_: Exception) { } }
    }
    private val transfers = ConcurrentHashMap.newKeySet<Transfer>()
    private fun pool(name: String) = ThreadPoolExecutor(
        2, 2, 0L, TimeUnit.MILLISECONDS, ArrayBlockingQueue(16),
        { task -> Thread(task, name).apply { isDaemon = true } },
        ThreadPoolExecutor.AbortPolicy(),
    )
    private val readers = pool("loom-ob-pipe-read")
    private val writers = pool("loom-ob-pipe-write")
    @Volatile private var closed = false

    fun send(peer: Messenger, what: Int, session: String, id: String, payload: String,
             error: Boolean = false, failed: () -> Unit) {
        if (closed || payload.length > WorkerFrames.MAX_BYTES) { failed(); return }
        var read: ParcelFileDescriptor? = null
        var transfer: Transfer? = null
        try {
            // Messenger duplicates this read descriptor; we close our local copy
            // after sending it. A reliable pipe's duplicate close publishes a
            // premature status and makes the remote EOF check fail. This protocol
            // uses bounded length + strict UTF-8 + EOF, not PFD close-status data.
            val pair = ParcelFileDescriptor.createPipe()
            read = pair[0]
            val outgoing = Transfer(id, pair[1])
            transfer = outgoing
            transfers.add(outgoing)
            val message = WorkerProtocol.control(what, session).apply {
                arg1 = if (error) 1 else 0
                data.putString(WorkerProtocol.ID, id)
                data.putParcelable(WorkerProtocol.PIPE, read)
            }
            peer.send(message)
            writers.execute {
                try {
                    ParcelFileDescriptor.AutoCloseOutputStream(outgoing.fd).use {
                        WorkerFrames.write(it, payload)
                    }
                } catch (_: Exception) { main.post { failed() } }
                finally { outgoing.close(); transfers.remove(outgoing) }
            }
        } catch (_: Exception) {
            transfer?.let { it.close(); transfers.remove(it) }
            failed()
        } finally { try { read?.close() } catch (_: Exception) { } }
    }

    @Suppress("DEPRECATION")
    fun receive(message: Message, id: String, completed: (Result<String>) -> Unit) {
        val fd = message.data.getParcelable<ParcelFileDescriptor>(WorkerProtocol.PIPE)
        if (fd == null) { completed(Result.failure(IllegalStateException("worker_pipe_missing"))); return }
        if (closed) { fd.close(); return }
        val incoming = Transfer(id, fd)
        transfers.add(incoming)
        try {
            readers.execute {
                val result = try {
                    ParcelFileDescriptor.AutoCloseInputStream(fd).use { Result.success(WorkerFrames.read(it)) }
                } catch (_: Exception) {
                    Result.failure(IllegalStateException("worker_pipe_failed"))
                } finally { incoming.close(); transfers.remove(incoming) }
                main.post { completed(result) }
            }
        } catch (_: Exception) {
            incoming.close(); transfers.remove(incoming)
            completed(Result.failure(IllegalStateException("worker_busy")))
        }
    }

    fun cancel(id: String) {
        transfers.filter { it.id == id }.forEach { it.close(); transfers.remove(it) }
    }

    fun close() {
        closed = true
        transfers.forEach { it.close() }
        transfers.clear()
        readers.shutdownNow()
        writers.shutdownNow()
    }

    companion object {
        @Suppress("DEPRECATION")
        fun discard(message: Message) {
            try { message.data.getParcelable<ParcelFileDescriptor>(WorkerProtocol.PIPE)?.close() }
            catch (_: Exception) { }
        }
    }
}
