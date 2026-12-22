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

/**
 * What the worker needs to download a live attachment again after a restart.
 * Only invoked by NativeSession's single worker. Descriptors hold download
 * credentials, so they stay in the worker's directory, sealed with their own
 * key, and never reach the UI's history snapshot.
 */
internal class LiveMediaStore(private val directory: File, private val call: MethodCall) {
    private val scope = requireNotNull(call.argument<String>("scope"))
    private val root = File(directory, "live-media-$scope")
    private val alias = "dev.petalnet.loom.live-media.$scope"
    private val store by lazy { KeyStore.getInstance("AndroidKeyStore").apply { load(null) } }

    private fun key(create: Boolean): SecretKey {
        store.getKey(alias, null)?.let { return it as SecretKey }
        check(create)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
            generateKey()
        }
    }

    private fun save(id: String, bytes: ByteArray) {
        require(bytes.size in 1..MAX_BYTES)
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.ENCRYPT_MODE, key(true))
        check(cipher.iv.size == 12)
        cipher.updateAAD("$alias/$id".toByteArray())
        val sealed = cipher.doFinal(bytes)
        check(root.isDirectory || root.mkdirs())
        val file = AtomicFile(File(root, id))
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
        root.listFiles()?.takeIf { it.size > MAX_FILES }?.sortedBy { it.lastModified() }
            ?.dropLast(MAX_FILES)?.forEach { it.delete() }
    }

    private fun load(id: String): ByteArray? {
        val file = File(root, id)
        if (!file.exists()) return null
        val bytes = AtomicFile(file).readFully()
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, bytes, 0, 12))
        cipher.updateAAD("$alias/$id".toByteArray())
        return cipher.doFinal(bytes, 12, bytes.size - 12)
    }

    fun run(): Any? {
        require(scope.matches(Regex("[0-9a-f]{32}")))
        check(File(directory, "loom-history-scope").readText() == scope)
        if (call.method == "mediaClear") {
            check(root.deleteRecursively())
            store.deleteEntry(alias)
            return null
        }
        val id = requireNotNull(call.argument<String>("id"))
        require(id.matches(Regex("[A-Za-z0-9_-]{32}")))
        when (call.method) {
            "mediaSave" -> save(id, requireNotNull(call.argument<ByteArray>("bytes")))
            "mediaLoad" -> return load(id)
            "mediaForget" -> AtomicFile(File(root, id)).delete()
            else -> error("Unknown media operation")
        }
        return null
    }

    private companion object {
        const val TRANSFORM = "AES/GCM/NoPadding"
        const val MAX_BYTES = 512 * 1024
        const val MAX_FILES = 2000
    }
}
