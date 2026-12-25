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
                synchronized(draftLock) {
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
                        "setAside" -> {
                            setAside(call.arguments as String)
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

    /** Where a draft is, or with [aside] where one goes that can't be read. That
     * is named like any other draft, so every sign-out that erases those erases it. */
    private fun file(scope: String, aside: Boolean = false): AtomicFile {
        val name = if (aside) "$scope aside" else scope
        val digest = MessageDigest.getInstance("SHA-256").digest(name.toByteArray())
        val prefix = if (isAppleDraft(scope)) "imessage-draft-" else "draft-"
        return AtomicFile(File(directory, prefix + digest.joinToString("") { "%02x".format(it) }))
    }

    private fun key(scope: String, create: Boolean): SecretKey {
        val keyName = if (isAppleDraft(scope)) APPLE_DRAFT_KEY else alias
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

    /** Moves a draft out of the way as it is, over the last one moved. */
    private fun setAside(scope: String) {
        val path = file(scope).baseFile.path
        // Old phones keep the draft itself in .bak while it is being replaced.
        for (from in listOf(File(path), File("$path.bak"))) {
            check(from.renameTo(file(scope, aside = true).baseFile) || !from.exists())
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

    private companion object {
        const val alias = "dev.petalnet.loom.media.v1"
        const val transform = "AES/GCM/NoPadding"
        const val limit = 32 * 1024 * 1024
    }
}
