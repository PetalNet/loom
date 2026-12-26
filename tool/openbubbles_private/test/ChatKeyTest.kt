package dev.petalnet.loom_ui_shell

import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.security.Key
import java.security.KeyStore
import java.security.KeyStoreSpi
import java.security.cert.Certificate
import java.util.Date
import javax.crypto.SecretKey
import javax.crypto.spec.SecretKeySpec

/** [store], whose keys come without a password as the Keystore's do. */
private class Unlocked(val store: KeyStore) : KeyStoreSpi() {
    override fun engineGetKey(alias: String, password: CharArray?): Key? = store.getKey(alias, CharArray(0))
    override fun engineDeleteEntry(alias: String) = store.deleteEntry(alias)
    override fun engineContainsAlias(alias: String) = store.containsAlias(alias)
    override fun engineAliases() = store.aliases()
    override fun engineSize() = store.size()
    override fun engineLoad(stream: InputStream?, password: CharArray?) = Unit
    override fun engineStore(stream: OutputStream?, password: CharArray?) = Unit
    override fun engineGetCertificateChain(alias: String?): Array<Certificate>? = null
    override fun engineGetCertificate(alias: String?): Certificate? = null
    override fun engineGetCreationDate(alias: String?): Date? = null
    override fun engineGetCertificateAlias(cert: Certificate?): String? = null
    override fun engineIsKeyEntry(alias: String?) = true
    override fun engineIsCertificateEntry(alias: String?) = false
    override fun engineSetKeyEntry(a: String?, k: Key?, p: CharArray?, c: Array<Certificate>?) = error("read only")
    override fun engineSetKeyEntry(a: String?, k: ByteArray?, c: Array<Certificate>?) = error("read only")
    override fun engineSetCertificateEntry(a: String?, c: Certificate?) = error("read only")
}

// Standalone JVM exercise: compile with ChatKey.kt, AtomicFileStub.kt and
// android.jar. A JCEKS store in memory stands in for the Android Keystore.
fun main() {
    val alias = "dev.petalnet.loom.chats.v1.imessage"
    val store = KeyStore.getInstance("JCEKS").apply { load(null, null) }
    val lock = KeyStore.PasswordProtection(CharArray(0))
    var made = 0
    // The Keystore holds on to what it makes, and gives it without a password.
    val keys = object : KeyStore(Unlocked(store), null, "test") {}.apply { load(null) }
    val generate: () -> SecretKey = {
        made++
        SecretKeySpec(ByteArray(32) { made.toByte() }, "AES").also {
            store.setEntry(alias, KeyStore.SecretKeyEntry(it), lock)
        }
    }
    val dir = Files.createTempDirectory("loom-chat-key").toFile()
    try {
        fun get() = ChatKey(dir, { keys }, generate).get()
        val file = dir.resolve("imessage-chats-key")
        val key = get()
        check(key.size == 32 && key.any { it != 0.toByte() })
        check(made == 1 && get().contentEquals(key) && made == 1)
        // What is on disk is not the key.
        val sealed = file.readBytes()
        check(sealed.size == 60)
        check((0..28).none { sealed.copyOfRange(it, it + 32).contentEquals(key) })

        // A damaged one is neither used nor replaced: the chats would go too.
        file.writeBytes(sealed.copyOf().also { it[20] = (it[20] + 1).toByte() })
        check(runCatching(::get).isFailure)
        file.writeBytes(sealed.copyOf(59))
        check(runCatching(::get).isFailure && file.length() == 59L)
        file.writeBytes(sealed)
        check(get().contentEquals(key))
        // Nor is one whose Keystore entry is gone.
        store.deleteEntry(alias)
        check(runCatching(::get).isFailure && made == 1)

        // After an erase the next login gets another.
        dir.resolve("imessage-chats-key.bak").writeText("x")
        dir.resolve("imessage-chats-key.new").writeText("x")
        eraseChatKey(dir, keys)
        check(dir.list()!!.isEmpty() && !store.containsAlias(alias))
        eraseChatKey(dir, keys)
        check(!get().contentEquals(key) && made == 2)
    } finally {
        dir.deleteRecursively()
    }
    println("chat key: ok")
}
