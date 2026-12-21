package dev.petalnet.loom_ui_shell

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.DataInputStream
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONArray
import org.json.JSONObject

private const val MAX_HISTORY_BYTES = 8 * 1024 * 1024

/** Only the private worker supplies the opaque login generation. Never infer an
 * account from a phone number (which can be reassigned) or a Matrix identity. */
internal interface LiveSnapshots {
    fun read(scope: String): JSONArray
    fun write(scope: String, rows: JSONArray)
    fun clear(scope: String)
}

internal class AndroidLiveSnapshots(context: Context) : LiveSnapshots {
    private val dir = context.noBackupFilesDir
    private fun file(scope: String) = AtomicFile(File(dir, "loom-live-$scope"))
    private fun alias(scope: String) = "dev.petalnet.loom.live.v1.$scope"
    private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun key(scope: String, create: Boolean): SecretKey {
        val name = alias(scope)
        store().getKey(name, null)?.let { return it as SecretKey }
        check(create)
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(name, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    override fun clear(scope: String) {
        val file = file(scope)
        store().deleteEntry(alias(scope))
        file.delete()
        check(!file.baseFile.exists() && !File(file.baseFile.path + ".bak").exists())
    }

    override fun read(scope: String): JSONArray {
        val file = file(scope)
        val stream = try {
            file.openRead()
        } catch (e: FileNotFoundException) {
            if (file.baseFile.exists() || File(file.baseFile.path + ".bak").exists()) throw e
            return JSONArray()
        }
        val bytes = stream.use {
            check(it.channel.size() in 30L..(MAX_HISTORY_BYTES + 28L))
            it.readBytes()
        }
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.DECRYPT_MODE, key(scope, false), GCMParameterSpec(128, bytes, 0, 12))
        cipher.updateAAD(alias(scope).toByteArray())
        val plain = cipher.doFinal(bytes, 12, bytes.size - 12)
        return JSONArray(String(plain, Charsets.UTF_8))
    }

    override fun write(scope: String, rows: JSONArray) {
        val bytes = rows.toString().toByteArray()
        check(bytes.size <= MAX_HISTORY_BYTES)
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.ENCRYPT_MODE, key(scope, true))
        cipher.updateAAD(alias(scope).toByteArray())
        val nonce = cipher.iv
        check(nonce.size == 12)
        val encrypted = cipher.doFinal(bytes)
        val file = file(scope)
        val out = file.startWrite()
        try {
            out.write(nonce)
            out.write(encrypted)
            out.fd.sync()
            file.finishWrite(out)
        } catch (e: Exception) {
            file.failWrite(out)
            throw e
        }
        // AtomicFile.finishWrite logs some rename failures rather than
        // throwing. Check that the replacement is the one we just wrote.
        file.openRead().use { stream ->
            check(stream.channel.size() == encrypted.size.toLong() + nonce.size)
            val actual = ByteArray(nonce.size)
            DataInputStream(stream).readFully(actual)
            check(nonce.contentEquals(actual))
        }
    }

    private companion object {
        const val TRANSFORM = "AES/GCM/NoPadding"
    }
}

/** Confined to the channel's serial history executor. A snapshot is display
 * data, never an outbox. Worker operations are not replayed on a storage error. */
internal class LiveHistory(private val disk: LiveSnapshots) {
    private var active: String? = null
    private var handles: Set<String> = emptySet()
    private var saved = linkedMapOf<String, JSONObject>()

    private var dirty = false

    // Only retry local writes. Never submit a send, mutation or receipt here.
    private fun flush() {
        if (dirty) {
            disk.write(checkNotNull(active), JSONArray(saved.values))
            dirty = false
        }
    }

    fun disconnect() {
        try {
            flush()
        } catch (_: Exception) {
            // Never retain plaintext between owners. A failed save leaves the
            // last good snapshot intact and was reported on its poll.
        }
        forget()
    }

    private fun forget() {
        dirty = false
        active = null
        handles = emptySet()
        saved.clear()
    }

    fun merge(type: String, value: String, first: Boolean): String {
        val state = JSONObject(value)
        val clear = type == "clearHistory" && state.isNull("errorCode")
        if (!state.optBoolean("connected") || type == "stop") {
            disconnect()
            state.put("messages", JSONArray())
            if (clear) state.put("errorCode", "history_unavailable")
            return state.toString()
        }
        try {
            val scope = state.getString("historyScope")
            require(scope.matches(Regex("[0-9a-f]{32}")))
            val own = state.getJSONArray("handles").let { list ->
                (0 until list.length()).map { list.getString(it) }.toSet()
            }
            require(own.isNotEmpty())
            val restore = first || scope != active || own != handles || type == "start"
            if (clear) {
                if (scope != active) disconnect()
                disk.clear(scope)
                forget()
            }
            if (scope != active) {
                disconnect()
                val rows = disk.read(scope)
                for (i in 0 until rows.length()) {
                    val row = project(rows.getJSONObject(i))
                    saved[row.getString("id")] = row
                }
                active = scope
            }
            handles = own
            val live = state.getJSONArray("messages")
            val incoming = linkedMapOf<String, JSONObject>()
            val updated = linkedMapOf<String, JSONObject>()
            for (i in 0 until live.length()) {
                val original = live.getJSONObject(i)
                if (!belongs(original, own)) continue
                val row = project(original)
                val id = row.getString("id")
                val previous = saved[id]
                if (previous != null) {
                    // A GUID may update only its own route, and a replay must
                    // never resurrect text hidden by a completed unsend.
                    check(previous.getString("sender") == row.getString("sender") &&
                        previous.getString("recipient") == row.getString("recipient"))
                    if (previous.optBoolean("unsent") && !row.optBoolean("unsent")) {
                        incoming[id] = previous
                        continue
                    }
                    if (!row.optBoolean("unsent")) {
                        if (previous.optBoolean("edited") && !row.optBoolean("edited")) {
                            incoming[id] = previous
                            continue
                        }
                        val receipt = previous.optString("receipt")
                        if (receipt == "read" || (receipt == "delivered" && !row.has("receipt"))) {
                            row.put("receipt", receipt)
                            original.put("receipt", receipt)
                        }
                    }
                }
                incoming[id] = original
                if (previous?.toString() != row.toString()) updated[id] = row
            }
            if (updated.isNotEmpty()) {
                val next = LinkedHashMap(saved).apply { putAll(updated) }
                // Bound the in-memory view even when the filesystem is full.
                // Never evict earlier conversations to accommodate a new row.
                if (next.size > 20000 || JSONArray(next.values).toString().toByteArray().size > MAX_HISTORY_BYTES) {
                    state.put("historyUnavailable", true)
                } else {
                    saved = next
                    dirty = true
                }
            }
            try {
                flush()
            } catch (_: Exception) {
                // The worker window is short. Retain rows for the next poll
                // even if that poll no longer contains these particular IDs.
                state.put("historyUnavailable", true)
            }
            if (restore || clear) {
                val merged = (saved + incoming).values.filter { belongs(it, own) }
                    .sortedBy { it.getLong("time") }
                state.put("messages", JSONArray(merged))
                state.put("historyRestored", true)
            } else {
                state.put("messages", JSONArray(incoming.values))
            }
        } catch (_: Exception) {
            disconnect()
            state.put("historyUnavailable", true)
            if (clear) state.put("errorCode", "history_unavailable")
        }
        return state.toString()
    }

    private fun belongs(row: JSONObject, own: Set<String>): Boolean {
        val sender = row.getString("sender")
        val recipient = row.getString("recipient")
        val mine = row.getBoolean("mine")
        return (if (mine) sender else recipient) in own &&
            own.none { it.equals(if (mine) recipient else sender, ignoreCase = true) }
    }

    // Deliberately whitelist fields, excluding login details, native handles,
    // challenge information, send capabilities and pending operation payloads.
    private fun project(row: JSONObject): JSONObject {
        val id = row.getString("id")
        val text = row.getString("text")
        val mine = row.getBoolean("mine")
        require(id.matches(GUID) && text.length <= 16384)
        val unsent = row.optBoolean("unsent")
        val status = when {
            !mine -> "received"
            row.optString("status") == "submitted" -> "submitted"
            else -> "uncertain"
        }
        val result = JSONObject()
            .put("id", id)
            .put("sender", row.getString("sender"))
            .put("recipient", row.getString("recipient"))
            .put("mine", mine)
            .put("time", row.getLong("time"))
            .put("text", if (unsent) "Message unsent" else text)
            .put("status", status)
            .put("actionable", false)
        if (unsent) return result.put("unsent", true)
        if (row.optBoolean("edited")) result.put("edited", true)
        (row.opt("faceTimeInvitation") as? Boolean)?.let { result.put("faceTimeInvitation", it) }
        val receipt = row.optString("receipt")
        if (receipt == "delivered" || receipt == "read") result.put("receipt", receipt)
        row.optString("replyTo").takeIf { it.matches(GUID) }?.let { result.put("replyTo", it) }
        row.optJSONObject("reactions")?.let { reactions ->
            val kept = JSONObject()
            for (from in listOf(row.getString("sender"), row.getString("recipient"))) {
                val reaction = reactions.optString(from)
                if (reaction in REACTIONS) kept.put(from, reaction)
            }
            if (kept.length() > 0) result.put("reactions", kept)
        }
        row.optJSONObject("game")?.let { game ->
            val url = game.opt("url") as? String
            val live = game.opt("isLive") as? Boolean
            val session = game.opt("session") as? String
            if (url != null && url.length in 1..8192 && live != null &&
                (game.isNull("session") || (session != null && session.length <= 128))) {
                result.put("game", JSONObject().put("url", url)
                    .put("isLive", live).put("session", session ?: JSONObject.NULL))
            }
        }
        return result
    }

    private companion object {
        val GUID = Regex("[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}")
        val REACTIONS = setOf("heart", "like", "dislike", "laugh", "emphasize", "question")
    }
}
