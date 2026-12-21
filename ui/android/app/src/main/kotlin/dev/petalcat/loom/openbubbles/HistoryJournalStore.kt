package dev.petalcat.loom.openbubbles

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.MethodCall
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONObject

/**
 * Only invoked by NativeSession's single worker. An immutable encrypted page
 * precedes its atomic head swap. After a crash an unreferenced tail is ignored
 * and overwritten on retry. A separate alias keeps staging independent of
 * imported history and the engine's registration.
 */
internal class HistoryJournalStore(private val directory: File, private val call: MethodCall) {
    private val scope = requireNotNull(call.argument<String>("scope"))
    private val root = File(directory, "history-staging-$scope")
    private val alias = "dev.petalnet.loom.history-staging.$scope"
    private val store by lazy { KeyStore.getInstance("AndroidKeyStore").apply { load(null) } }
    private val section by lazy {
        requireNotNull(call.argument<String>("section")).also {
            require(it in setOf("chats", "attachments", "messages"))
        }
    }

    private fun checkCurrent() {
        require(scope.matches(Regex("[0-9a-f]{32}")))
        check(File(directory, "loom-history-scope").readText() == scope)
    }

    private val key by lazy {
        val existing = store.getKey(alias, null)
        if (existing != null) existing as SecretKey else {
            check(call.method == "historyCommit" && root.listFiles()?.isEmpty() == true)
            KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
                init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256).build())
                generateKey()
            }
        }
    }

    private fun write(name: String, bytes: ByteArray) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        check(cipher.iv.size == 12)
        cipher.updateAAD("$alias/$section/$name".toByteArray())
        val sealed = cipher.doFinal(bytes)
        val file = AtomicFile(File(root, "$section-$name"))
        checkCurrent()
        val out = file.startWrite()
        try {
            out.write(cipher.iv)
            out.write(sealed)
            out.fd.sync()
            file.finishWrite(out)
        } catch (error: Exception) {
            file.failWrite(out)
            throw error
        }
        // AtomicFile.finishWrite can report rename failures only through Log.
        check(file.readFully().let {
            it.size == 12 + sealed.size && it.copyOfRange(0, 12).contentEquals(cipher.iv) &&
                it.copyOfRange(12, it.size).contentEquals(sealed)
        })
    }

    private fun read(name: String): ByteArray {
        val bytes = AtomicFile(File(root, "$section-$name")).readFully()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, 12))
        cipher.updateAAD("$alias/$section/$name".toByteArray())
        return cipher.doFinal(bytes, 12, bytes.size - 12)
    }

    fun run(): Any? {
        checkCurrent()
        if (call.method == "historyClear") {
            check(root.deleteRecursively())
            store.deleteEntry(alias)
            return null
        }
        val head = if (File(root, "$section-head").exists() || File(root, "$section-head.bak").exists()) {
            JSONObject(String(read("head"), Charsets.UTF_8))
        } else null
        val pages = head?.getInt("pages") ?: 0
        val count = head?.getInt("count") ?: 0
        val skipped = head?.getInt("skipped") ?: 0
        return when (call.method) {
            "historyHead" -> head?.let {
                mapOf("pages" to pages, "count" to count, "skipped" to skipped,
                    "cursor" to it.getString("cursor"), "complete" to it.getBoolean("complete"))
            }
            "historyPage", "historyEnd" -> {
                val index = requireNotNull(call.argument<Int>("index"))
                require(index in 0 until pages)
                if (call.method == "historyPage") read("page-$index")
                else String(read("end-$index"), Charsets.UTF_8).toInt()
            }
            "historyCommit" -> {
                check(head?.getString("cursor") == call.argument<String>("previous"))
                check(head?.getBoolean("complete") != true)
                val cursor = requireNotNull(call.argument<String>("cursor"))
                val complete = requireNotNull(call.argument<Boolean>("complete"))
                val size = requireNotNull(call.argument<Int>("count"))
                val dropped = requireNotNull(call.argument<Int>("skipped"))
                val bytes = requireNotNull(call.argument<ByteArray>("bytes"))
                require(size in 0..512 && dropped in 0..size && bytes.size <= 9 * 1024 * 1024)
                require(cursor.length <= 65536 && (complete || cursor.isNotEmpty()))
                val end = Math.addExact(count, size)
                val next = JSONObject().put("pages", Math.addExact(pages, 1))
                    .put("cursor", cursor).put("complete", complete)
                    .put("count", end).put("skipped", Math.addExact(skipped, dropped))
                check(root.isDirectory || root.mkdirs())
                write("page-$pages", bytes)
                write("end-$pages", end.toString().toByteArray())
                write("head", next.toString().toByteArray())
                null
            }
            else -> error("Unknown journal operation")
        }
    }
}
