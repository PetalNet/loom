package dev.petalnet.loom_ui_shell

import android.security.keystore.KeyPermanentlyInvalidatedException
import android.util.AtomicFile
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** What is saved can never be read again, whenever it is tried. */
internal class DamagedDraft : Exception()

/** The encrypted drafts in [directory]. Any failure but [DamagedDraft] may pass,
 * so it says nothing about the draft. [generate] makes the key of a name. */
internal class DraftFiles(
    private val directory: File,
    private val keys: () -> KeyStore,
    private val generate: (String) -> SecretKey,
) {
    /** Where a draft is, or with [aside] where one is kept that can't be read. That
     * is named like any other draft, so every sign-out that erases those erases it. */
    internal fun path(scope: String, aside: Boolean = false): File {
        val name = if (aside) "$scope aside" else scope
        val digest = MessageDigest.getInstance("SHA-256").digest(name.toByteArray())
        val prefix = if (isAppleDraft(scope)) "imessage-draft-" else "draft-"
        return File(directory, prefix + digest.joinToString("") { "%02x".format(it) })
    }

    /** Null only if there is certainly no such key: the Keystore can also answer
     * null, or fail, while it is not ready. */
    private fun key(name: String): SecretKey? {
        val store = keys()
        store.getKey(name, null)?.let { return it as SecretKey }
        check(name !in store.aliases().toList())
        return null
    }

    private fun keyName(scope: String) = if (isAppleDraft(scope)) APPLE_DRAFT_KEY else MATRIX_DRAFT_KEY

    private fun encrypt(scope: String, data: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORM)
        val name = keyName(scope)
        try {
            cipher.init(Cipher.ENCRYPT_MODE, key(name) ?: generate(name))
        } catch (_: KeyPermanentlyInvalidatedException) {
            cipher.init(Cipher.ENCRYPT_MODE, generate(name))
        }
        cipher.updateAAD(scope.toByteArray())
        val iv = cipher.iv
        check(iv.size == 12)
        return iv + cipher.doFinal(data)
    }

    /** Saves [data], or deletes the draft if there is none. With [aside] the draft
     * it replaces can't be read, and is kept apart unless one is already. Until the
     * last step, which happens at once or not at all, the old draft is in place. */
    fun save(scope: String, data: ByteArray?, aside: Boolean = false) {
        val target = AtomicFile(path(scope))
        if (data == null) {
            target.delete()
            check(!target.baseFile.exists() && !File(target.baseFile.path + ".bak").exists())
            return
        }
        require(data.size in 1..LIMIT)
        val sealed = encrypt(scope, data)
        val apart = path(scope, aside = true)
        if (aside && target.baseFile.exists() && !apart.exists()) {
            val copy = File(apart.path + ".new")
            target.baseFile.copyTo(copy, overwrite = true)
            check(copy.renameTo(apart))
        }
        val out = target.startWrite()
        try {
            out.write(sealed)
            out.fd.sync()
            target.finishWrite(out)
        } catch (e: Exception) {
            target.failWrite(out)
            throw e
        }
    }

    fun load(scope: String): ByteArray? {
        val target = AtomicFile(path(scope))
        val input = try {
            target.openRead()
        } catch (e: FileNotFoundException) {
            if (target.baseFile.exists() || File(target.baseFile.path + ".bak").exists()) throw e
            return null
        }
        val bytes = input.use {
            if (it.channel.size() !in 29L..(LIMIT + 28L)) throw DamagedDraft()
            it.readBytes()
        }
        val cipher = Cipher.getInstance(TRANSFORM)
        try {
            val key = key(keyName(scope)) ?: throw DamagedDraft()
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, 12))
            cipher.updateAAD(scope.toByteArray())
            return cipher.doFinal(bytes, 12, bytes.size - 12)
        } catch (_: AEADBadTagException) {
            throw DamagedDraft()
        } catch (_: KeyPermanentlyInvalidatedException) {
            throw DamagedDraft()
        }
    }

    internal companion object {
        const val MATRIX_DRAFT_KEY = "dev.petalnet.loom.media.v1"
        const val TRANSFORM = "AES/GCM/NoPadding"
        const val LIMIT = 32 * 1024 * 1024
    }
}
