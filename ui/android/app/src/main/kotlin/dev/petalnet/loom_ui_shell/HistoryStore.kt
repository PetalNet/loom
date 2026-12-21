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
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** One local, device-bound history snapshot, independent of every Matrix account. */
class HistoryStore(context: Context, messenger: BinaryMessenger) {
    private val base = File(context.noBackupFilesDir, "openbubbles-history")
    private val file = AtomicFile(base)

    init {
        MethodChannel(
            messenger, "dev.petalnet.loom/openbubbles_history",
            StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                // A replacement Flutter engine can briefly overlap the old one.
                synchronized(lock) {
                    when (call.method) {
                        "load" -> result.success(read())
                        "save" -> {
                            write(call.arguments as ByteArray)
                            result.success(null)
                        }
                        "clear" -> {
                            keyStore().deleteEntry(alias)
                            file.delete()
                            check(!base.exists() && !File(base.path + ".bak").exists())
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            } catch (_: Exception) {
                result.error("history_unavailable", "Cannot access local history.", null)
            }
        }
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun key(create: Boolean): SecretKey {
        val stored = keyStore().getKey(alias, null)
        if (stored != null) return stored as SecretKey
        check(create)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }

    private fun write(bytes: ByteArray) {
        require(bytes.size in 1..maxBytes)
        val cipher = Cipher.getInstance(transform)
        cipher.init(Cipher.ENCRYPT_MODE, key(create = true))
        val nonce = cipher.iv
        check(nonce.size == nonceSize)
        cipher.updateAAD(header)
        val encrypted = cipher.doFinal(bytes)
        val out = file.startWrite()
        try {
            out.write(header)
            out.write(nonce)
            out.write(encrypted)
            out.fd.sync()
            file.finishWrite(out)
        } catch (e: Exception) {
            file.failWrite(out)
            throw e
        }
    }

    private fun read(): ByteArray? {
        val stream = try {
            file.openRead()
        } catch (e: FileNotFoundException) {
            if (base.exists() || File(base.path + ".bak").exists()) throw e
            return null
        }
        return stream.use {
            val offset = header.size + nonceSize
            require(it.channel.size() in (offset + 17L)..(offset + maxBytes + 16L))
            val bytes = it.readBytes()
            require(bytes.copyOfRange(0, header.size).contentEquals(header))
            val cipher = Cipher.getInstance(transform)
            cipher.init(
                Cipher.DECRYPT_MODE, key(create = false),
                GCMParameterSpec(128, bytes, header.size, nonceSize)
            )
            cipher.updateAAD(header)
            cipher.doFinal(bytes, offset, bytes.size - offset)
        }
    }

    private companion object {
        val lock = Any()
        const val alias = "dev.petalnet.loom.openbubbles.history.v1"
        val header = "LOOMH1".toByteArray(Charsets.US_ASCII)
        const val nonceSize = 12
        const val transform = "AES/GCM/NoPadding"
        const val maxBytes = 48 * 1024 * 1024
    }
}
