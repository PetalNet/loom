package dev.petalnet.loom_ui_shell

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.security.Key
import java.security.KeyStore
import java.security.KeyStoreSpi
import java.security.UnrecoverableKeyException
import java.security.cert.Certificate
import java.util.Collections
import java.util.Date
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/** Keys in memory, with the ways the Keystore has of failing for a moment. */
private class Keys(val held: MutableMap<String, SecretKey> = mutableMapOf()) : KeyStoreSpi() {
    /** Says there is no key, although there is. */
    var forgetful = false
    var busy = false
    override fun engineGetKey(alias: String, password: CharArray?): Key? {
        if (busy) throw UnrecoverableKeyException()
        return if (forgetful) null else held[alias]
    }
    override fun engineAliases() = Collections.enumeration(held.keys.toList())
    override fun engineContainsAlias(alias: String) = alias in held
    override fun engineDeleteEntry(alias: String) = Unit.also { held.remove(alias) }
    override fun engineSize() = held.size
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

    fun store(): KeyStore = object : KeyStore(this, null, "test") {}.apply { load(null) }
}

// Standalone JVM exercise: compile with DraftFiles.kt, AppleFiles.kt and what
// that needs (EngineKeyAliases.kt, LiveHistory.kt), AtomicFileStub.kt, android.jar
// and org.json, and run with AtomicFileStub.kt's classes before android.jar.
fun main() {
    val dir = Files.createTempDirectory("drafts").toFile()
    try {
        for (scope in listOf(
            """["loom.media.v1","@lena:example.org","!room:example.org"]""",
            """["loom.media.v1","local:imessage:text","local:imessage:room"]""",
        )) exercise(dir, scope)
    } finally {
        dir.deleteRecursively()
    }
    println("drafts give way only when damaged")
}

private fun exercise(dir: File, scope: String) {
    val keys = Keys()
    var made = 0
    val drafts = DraftFiles(dir, keys::store) { name ->
        made++
        KeyGenerator.getInstance("AES").apply { init(256) }.generateKey().also { keys.held[name] = it }
    }
    val file = drafts.path(scope)
    val apart = drafts.path(scope, aside = true)
    fun damaged() = runCatching { drafts.load(scope) }.exceptionOrNull() is DamagedDraft
    fun unavailable() = runCatching { drafts.load(scope) }.exceptionOrNull().let { it != null && it !is DamagedDraft }
    val old = "old".toByteArray()
    val new = "new".toByteArray()

    check(drafts.load(scope) == null)
    drafts.save(scope, old)
    check(drafts.load(scope).contentEquals(old))

    // A Keystore that fails for a moment says nothing about the draft, and
    // never has its key replaced.
    keys.busy = true
    check(unavailable() && runCatching { drafts.save(scope, new) }.isFailure)
    keys.busy = false
    keys.forgetful = true
    check(unavailable() && runCatching { drafts.save(scope, new) }.isFailure)
    keys.forgetful = false
    check(made == 1 && drafts.load(scope).contentEquals(old))

    // Changed, cut short, or without its key it is gone for good.
    val sealed = file.readBytes()
    file.writeBytes(sealed.copyOf().also { it[20] = (it[20] + 1).toByte() })
    check(damaged())
    file.writeBytes(sealed.copyOf(12))
    check(damaged())
    file.writeBytes(sealed)
    keys.held.clear()
    check(damaged())

    // Nothing moves until the new draft is sealed.
    keys.busy = true
    check(runCatching { drafts.save(scope, new, aside = true) }.isFailure)
    check(file.readBytes().contentEquals(sealed) && !apart.exists())
    keys.busy = false
    // Nor does the old one go if the new one can't be written.
    val blocked = File(file.path + ".new").apply { mkdir() }
    check(runCatching { drafts.save(scope, new, aside = true) }.isFailure)
    check(file.readBytes().contentEquals(sealed))
    blocked.delete()
    drafts.save(scope, new, aside = true)
    check(drafts.load(scope).contentEquals(new) && apart.readBytes().contentEquals(sealed))
    // The one kept apart stays the first.
    file.writeBytes(byteArrayOf(1))
    drafts.save(scope, new, aside = true)
    check(drafts.load(scope).contentEquals(new) && apart.readBytes().contentEquals(sealed))

    drafts.save(scope, null)
    check(drafts.load(scope) == null && apart.exists())
    if (isAppleDraft(scope)) {
        // Signing out of iMessage finds what was kept apart by its name.
        check(apart.name in appleDrafts(dir.list()))
        eraseAppleDrafts(dir, keys.store())
        check(!apart.exists())
    }
}
