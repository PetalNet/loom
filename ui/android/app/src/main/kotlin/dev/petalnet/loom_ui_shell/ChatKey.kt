package dev.petalnet.loom_ui_shell

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

private const val ALIAS = "dev.petalnet.loom.chats.v1.imessage"
private const val NAME = "imessage-chats-key"

/** The key the core encrypts its iMessage chats with. The core is not Kotlin, so
 * it needs the bytes; on disk they are locked with a Keystore entry that never
 * leaves the phone's secure hardware. */
internal class ChatKey(
    private val directory: File,
    private val keys: () -> KeyStore,
    private val generate: () -> SecretKey = ::keystoreKey,
) {
    /** The saved key, or a new one. Fails, and makes no other, while there is one
     * that can't be read: what it locked would be lost with it. */
    fun get(): ByteArray {
        val file = AtomicFile(File(directory, NAME))
        if (chatKeyFiles(directory).isNotEmpty()) {
            val bytes = file.readFully()
            check(bytes.size == 12 + 32 + 16)
            val cipher = Cipher.getInstance(TRANSFORM)
            val key = checkNotNull(keys().getKey(ALIAS, null)) as SecretKey
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, 12))
            cipher.updateAAD(ALIAS.toByteArray())
            return cipher.doFinal(bytes, 12, bytes.size - 12)
        }
        val key = ByteArray(32).also(SecureRandom()::nextBytes)
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.ENCRYPT_MODE, keys().getKey(ALIAS, null) as SecretKey? ?: generate())
        cipher.updateAAD(ALIAS.toByteArray())
        check(cipher.iv.size == 12)
        val sealed = cipher.iv + cipher.doFinal(key)
        val out = file.startWrite()
        try {
            out.write(sealed)
            out.fd.sync()
            file.finishWrite(out)
        } catch (e: Exception) {
            file.failWrite(out)
            throw e
        }
        // AtomicFile logs some failures instead of throwing.
        check(file.readFully().contentEquals(sealed))
        return key
    }

    private companion object {
        const val TRANSFORM = "AES/GCM/NoPadding"
    }
}

/** The key's file, counting one that was only half replaced. */
internal fun chatKeyFiles(directory: File): List<File> =
    listOf("", ".bak").map { File(directory, NAME + it) }.filter(File::exists)

/** Without this key nothing of the core's copy can be read, even where the file
 * itself is left behind. */
internal fun eraseChatKey(directory: File, keys: KeyStore) {
    keys.deleteEntry(ALIAS)
    for (suffix in listOf("", ".new", ".bak")) {
        val file = File(directory, NAME + suffix)
        check(file.delete() || !file.exists())
    }
}

private fun keystoreKey(): SecretKey {
    val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
    gen.init(
        KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
    )
    return gen.generateKey()
}
