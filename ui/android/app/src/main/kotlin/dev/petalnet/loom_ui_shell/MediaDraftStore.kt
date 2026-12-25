package dev.petalnet.loom_ui_shell

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Private, atomic snapshots. Neither filenames nor stored bytes contain room IDs. */
class MediaDraftStore(context: Context, messenger: BinaryMessenger) {
    private val directory = context.noBackupFilesDir

    init {
        MethodChannel(
            messenger, "dev.petalnet.loom/media_drafts",
            StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                synchronized(lock) {
                    when (call.method) {
                        "count", "discardAll" -> {
                            // One Matrix login per installation. iMessage files are not
                            // counted or touched here: its own sign-out erases them.
                            val pattern = Regex("draft-[a-f0-9]{64}(?:[.](?:new|bak))?")
                            val files = checkNotNull(directory.listFiles()).filter { pattern.matches(it.name) }
                            if (call.method == "discardAll") {
                                for (file in files) check(file.delete() || !file.exists())
                                KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(alias)
                            }
                            result.success(files.size)
                        }
                        "load" -> result.success(load(call.arguments as String))
                        "save" -> {
                            val args = call.arguments as List<*>
                            save(args[0] as String, args[1] as ByteArray?)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            } catch (_: Exception) {
                result.error("draft_unavailable", "Cannot access media draft.", null)
            }
        }
    }

    private fun file(scope: String): AtomicFile {
        val digest = MessageDigest.getInstance("SHA-256").digest(scope.toByteArray())
        val name = digest.joinToString("") { "%02x".format(it) }
        val prefix = if (isAppleDraft(scope)) "imessage-draft-" else "draft-"
        return AtomicFile(File(directory, prefix + name))
    }

    private fun key(scope: String, create: Boolean): SecretKey {
        val keyName = if (isAppleDraft(scope)) "$alias.imessage" else alias
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        store.getKey(keyName, null)?.let { return it as SecretKey }
        check(create)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(keyName,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
        }.generateKey()
    }

    private fun save(scope: String, data: ByteArray?) {
        val target = file(scope)
        if (data == null) {
            target.delete()
            check(!target.baseFile.exists() && !File(target.baseFile.path + ".bak").exists())
            return
        }
        require(data.size in 1..limit)
        val cipher = Cipher.getInstance(transform)
        cipher.init(Cipher.ENCRYPT_MODE, key(scope, true))
        cipher.updateAAD(scope.toByteArray())
        val iv = cipher.iv
        check(iv.size == 12)
        val out = target.startWrite()
        try {
            out.write(iv)
            out.write(cipher.doFinal(data))
            out.fd.sync()
            target.finishWrite(out)
        } catch (e: Exception) {
            target.failWrite(out)
            throw e
        }
    }

    private fun load(scope: String): ByteArray? {
        val target = file(scope)
        val input = try {
            target.openRead()
        } catch (e: FileNotFoundException) {
            if (target.baseFile.exists() || File(target.baseFile.path + ".bak").exists()) throw e
            return null
        }
        return input.use {
            val length = it.channel.size()
            require(length in 29L..(limit + 28L))
            val bytes = it.readBytes()
            val cipher = Cipher.getInstance(transform)
            cipher.init(Cipher.DECRYPT_MODE, key(scope, false), GCMParameterSpec(128, bytes, 0, 12))
            cipher.updateAAD(scope.toByteArray())
            cipher.doFinal(bytes, 12, bytes.size - 12)
        }
    }

    internal companion object {
        private val lock = Any()
        private const val alias = "dev.petalnet.loom.media.v1"
        private const val transform = "AES/GCM/NoPadding"
        private const val limit = 32 * 1024 * 1024

        /** iMessage sign-out: every iMessage draft, then its key. The next
         * draft saved makes a fresh one. Fails if anything is left, so the
         * sign-out can be tried again. */
        fun eraseApple(context: Context) = synchronized(lock) {
            eraseAppleDrafts(context.noBackupFilesDir)
            KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.run {
                deleteEntry("$alias.imessage")
                check(!containsAlias("$alias.imessage"))
            }
        }
    }
}
