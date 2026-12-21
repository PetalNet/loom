package dev.petalcat.loom.bridges.openbubbles

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.CharBuffer
import java.nio.charset.CodingErrorAction
import java.util.UUID

/** One bounded, strict UTF-8 frame; never includes a diagnostic body in errors. */
internal object WorkerFrames {
    const val MAX_BYTES = 3 * 1024 * 1024
    const val MAX_PENDING = 8
    const val DEFAULT_TIMEOUT_MS = 30_000L
    const val MAX_TIMEOUT_MS = 120_000L

    fun validId(value: String?): Boolean = try {
        value != null && value.length == 36 && UUID.fromString(value).toString() == value
    } catch (_: IllegalArgumentException) { false }

    fun decode(bytes: ByteArray): String {
        require(bytes.size <= MAX_BYTES) { "worker_payload_too_large" }
        return Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes)).toString()
    }

    fun encode(value: String): ByteArray {
        require(value.length <= MAX_BYTES) { "worker_payload_too_large" }
        val encoded = Charsets.UTF_8.newEncoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .encode(CharBuffer.wrap(value))
        require(encoded.remaining() <= MAX_BYTES) { "worker_payload_too_large" }
        return ByteArray(encoded.remaining()).also { encoded.get(it) }
    }

    fun write(output: OutputStream, value: String) {
        require(value.length <= MAX_BYTES) { "worker_payload_too_large" }
        val bytes = Charsets.UTF_8.newEncoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .encode(CharBuffer.wrap(value))
        require(bytes.remaining() <= MAX_BYTES) { "worker_payload_too_large" }
        val data = DataOutputStream(output)
        data.writeInt(bytes.remaining())
        val chunk = ByteArray(16 * 1024)
        while (bytes.hasRemaining()) {
            val count = minOf(bytes.remaining(), chunk.size)
            bytes.get(chunk, 0, count)
            data.write(chunk, 0, count)
        }
        data.flush()
    }

    fun read(input: InputStream): String {
        val data = DataInputStream(input)
        val length = data.readInt()
        require(length in 0..MAX_BYTES) { "worker_payload_too_large" }
        val bytes = ByteArray(length)
        data.readFully(bytes)
        require(data.read() == -1) { "worker_trailing_payload" }
        return decode(bytes)
    }
}

/** A completed/expired correlation is never admitted twice in one session. */
internal class WorkerAdmission(private val limit: Int = WorkerFrames.MAX_PENDING) {
    private val active = mutableSetOf<String>()
    private val recent = LinkedHashSet<String>()
    fun admit(id: String): Boolean {
        if (!WorkerFrames.validId(id) || id in active || id in recent || active.size >= limit) return false
        active.add(id)
        return true
    }
    fun finish(id: String): Boolean {
        if (!active.remove(id)) return false
        recent.add(id)
        if (recent.size > 256) recent.remove(recent.first())
        return true
    }
    fun contains(id: String): Boolean = id in active
    fun clear() { active.clear(); recent.clear() }
}

/** An unavailable connection or unknown PID is not evidence of native task termination. */
internal class WorkerOwnership {
    private var admitted = false
    fun admit() { admitted = true }
    fun canRelease(binderAlive: Boolean?, ownedProcessAlive: Boolean?): Boolean =
        !admitted || confirmsDeath(binderAlive, ownedProcessAlive)
    fun reset() { admitted = false }

    companion object {
        fun confirmsDeath(binderAlive: Boolean?, ownedProcessAlive: Boolean?): Boolean =
            binderAlive == false || ownedProcessAlive == false
    }
}
