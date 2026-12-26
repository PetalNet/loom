package dev.petalnet.loom_ui_shell

import dev.petalcat.loom.openbubbles.EngineKeyAliases
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.security.Key
import java.security.KeyStore
import java.security.KeyStoreSpi
import java.security.cert.Certificate
import java.util.Collections
import java.util.Date
import javax.crypto.spec.SecretKeySpec
import kotlin.concurrent.thread

/** Aliases only, and one that can refuse to go, as the Keystore can. */
private class Aliases(val held: MutableSet<String>, var stuck: String? = null) : KeyStoreSpi() {
    override fun engineAliases() = Collections.enumeration(held.toList())
    override fun engineContainsAlias(alias: String) = alias in held
    override fun engineDeleteEntry(alias: String) {
        check(alias != stuck)
        held.remove(alias)
    }
    override fun engineSize() = held.size
    override fun engineLoad(stream: InputStream?, password: CharArray?) = Unit
    override fun engineStore(stream: OutputStream?, password: CharArray?) = Unit
    override fun engineGetKey(alias: String?, password: CharArray?): Key? = null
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

// Standalone JVM exercise: compile with EngineKeyAliases.kt, LiveHistory.kt,
// AppleFiles.kt, ChatKey.kt, android.jar and org.json. A JCEKS store in memory stands in for the Android
// Keystore; no device, account or network is used.
fun main() {
    val instance = "4a647738-8024-4208-9114-d81159fc0409"
    val other = "7d1f0c52-6b3e-4c7a-9f0e-2a4b6c8d0e1f"
    val engine = EngineKeyAliases(instance)
    val store = KeyStore.getInstance("JCEKS").apply { load(null, null) }
    val lock = KeyStore.PasswordProtection(CharArray(0))
    fun put(alias: String) =
        store.setEntry(alias, KeyStore.SecretKeyEntry(SecretKeySpec(ByteArray(32) { 7 }, "AES")), lock)
    // JCEKS folds aliases to lower case, which every name here already is.
    val kept = listOf("dev.petalnet.loom.live.v1." + "1".repeat(32), "loom.matrix.store", "loom.openbubblesx.key")
    val erased = listOf(
        engine.physical("keystore:recovery:master"),
        engine.physical("keystore:wrap-key"),
        engine.physical("identity"),
        EngineKeyAliases(other).physical("identity"),
    )
    (kept + erased).forEach(::put)
    check(store.aliases().toList().mapNotNull(engine::logical).size == 3)

    EngineKeyAliases.eraseAll(store)
    check(store.aliases().toList().sorted() == kept.sorted())
    // The next login can make each key again: nothing answers to its name.
    check(erased.none(store::containsAlias))
    check(store.aliases().toList().mapNotNull(engine::logical).isEmpty())
    // Erasing with nothing to erase is not an error.
    EngineKeyAliases.eraseAll(store)

    val a = "1".repeat(32)
    val b = "2".repeat(32)
    val c = "3".repeat(32)
    check(liveScopes(null).isEmpty())
    check(
        liveScopes(
            arrayOf(
                "loom-live-$a", "loom-live-$a.bak", "loom-live-$b.new", "loom-live-$c.bak",
                // Not snapshots: wrong length, wrong case, another suffix, other files.
                "loom-live-" + "1".repeat(31), "loom-live-" + "A".repeat(32), "loom-live-$a.tmp",
                "xloom-live-$a", "local-bridges", "loom-live-",
            )
        ) == setOf(a, b, c)
    )

    // Every draft of the login is filed as one of its own, not as Matrix's.
    for (owner in listOf("local:imessage", "local:imessage:text", "local:imessage:unsent"))
        check(isAppleDraft("""["loom.media.v1","$owner","local:imessage:room:id"]"""))
    val room = "!${"a".repeat(64)}:imessage.loom.localhost"
    check(isAppleDraft("""["loom.media.v1","@lena:example.org","$room"]"""))
    check(!isAppleDraft("""["loom.media.v1","@lena:example.org","$room.example.org"]"""))
    check(!isAppleDraft("""["loom.media.v1","@lena:example.org","!room:example.org"]"""))
    check(!isAppleDraft("""["loom.media.v1","@lena:example.org","local:imessage:room"]"""))

    // iMessage drafts go, half-written ones too. Matrix drafts, the imported
    // engine and names that only look alike stay.
    val dir = Files.createTempDirectory("loom-erase").toFile()
    try {
        val draft = "d".repeat(64)
        val gone = listOf("imessage-draft-$draft", "imessage-draft-$draft.new", "imessage-draft-${"e".repeat(64)}.bak")
        val left = listOf(
            "draft-$draft", "draft-$draft.new", "draft-$draft.bak", "openbubbles-1.so",
            "imessage-draft-${"d".repeat(63)}", "imessage-draft-$draft.tmp", "ximessage-draft-$draft",
        )
        (gone + left).forEach { dir.resolve(it).writeText("x") }
        check(appleDrafts(dir.list()).sorted() == gone.sorted())
        // Their key goes with them, so the next draft makes a fresh one. The
        // key of the Matrix drafts stays.
        val matrixKey = "dev.petalnet.loom.media.v1"
        val held = Aliases(mutableSetOf(APPLE_DRAFT_KEY, matrixKey))
        val keys = held.store()
        eraseAppleDrafts(dir, keys)
        check(dir.list()!!.sorted() == left.sorted())
        check(held.held == setOf(matrixKey))
        eraseAppleDrafts(dir, keys)
        check(appleDrafts(null).isEmpty())
        // One that can't be deleted fails the sign-out rather than being left.
        dir.resolve("imessage-draft-$draft/held").run { parentFile.mkdir(); writeText("x") }
        check(runCatching { eraseAppleDrafts(dir, keys) }.isFailure)
        // So does a folder that can't be read, and a key that stays.
        check(runCatching { eraseAppleDrafts(dir.resolve("missing"), keys) }.isFailure)
        dir.resolve("imessage-draft-$draft").deleteRecursively()

        // "Sign out of iMessage" is offered for as long as any of a login is
        // here, and not for what stays after it.
        val state = dir.resolve("local-bridges/openbubbles/$instance").apply { mkdirs() }
        dir.resolve("local-alerts.json").writeText("{}")
        dir.resolve("local-people.json").writeText("{}")
        check(!hasAppleData(dir))
        for (file in listOf(
            state.resolve("loom-history-scope"),
            dir.resolve("loom-live-$a"), dir.resolve("loom-live-$a.bak"),
            dir.resolve("openbubbles-history"), dir.resolve("openbubbles-history.bak"),
            dir.resolve("imessage-draft-$draft.new"),
            dir.resolve("imessage-chats-key"), dir.resolve("imessage-chats-key.bak"),
        )) {
            file.writeText("x")
            check(hasAppleData(dir)) { file.name }
            check(file.delete() && !hasAppleData(dir))
        }
        check(runCatching { hasAppleData(dir.resolve("missing")) }.isFailure)

        // The whole sign-out: files and keys of the login go, and nothing else.
        state.deleteRecursively()
        val matrix = dir.list()!!.sorted() - "local-people.json"
        val liveKey = "dev.petalnet.loom.live.v1.$a"
        val chatKey = "dev.petalnet.loom.chats.v1.imessage"
        fun login() {
            state.mkdirs()
            for (file in listOf(
                state.resolve("loom-history-scope"), dir.resolve("loom-live-$a"), dir.resolve("loom-live-$a.new"),
                dir.resolve("imessage-draft-$draft"), dir.resolve("local-people.json"),
                dir.resolve("imessage-chats-key"),
            )) file.writeText("x")
            held.held.addAll(listOf(engine.physical("identity"), liveKey, chatKey, APPLE_DRAFT_KEY))
        }
        fun gone() = dir.list()!!.sorted() == matrix &&
            held.held == setOf(matrixKey) && !hasAppleData(dir)
        login()
        eraseAppleLogin(dir, keys)
        check(gone())

        // Whichever key can't be removed, the sign-out fails and the phone
        // still says that a login is here, so it can be tried again.
        for (key in listOf(engine.physical("identity"), liveKey, chatKey, APPLE_DRAFT_KEY)) {
            login()
            held.stuck = key
            check(runCatching { eraseAppleLogin(dir, keys) }.isFailure) { key }
            check(hasAppleData(dir)) { key }
            held.stuck = null
            eraseAppleLogin(dir, keys)
            check(gone()) { key }
        }

        // It waits for a draft being written, rather than erasing under it.
        login()
        val erasing: Thread
        synchronized(draftLock) {
            erasing = thread { eraseAppleLogin(dir, keys) }
            while (erasing.state != Thread.State.BLOCKED) check(erasing.isAlive).also { Thread.sleep(1) }
            check(dir.resolve("imessage-draft-$draft").exists())
        }
        erasing.join()
        check(gone())
    } finally {
        dir.deleteRecursively()
    }
    println("Sign-out erase checks passed")
}
