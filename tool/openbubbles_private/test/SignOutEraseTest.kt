package dev.petalnet.loom_ui_shell

import dev.petalcat.loom.openbubbles.EngineKeyAliases
import java.nio.file.Files
import java.security.KeyStore
import javax.crypto.spec.SecretKeySpec

// Standalone JVM exercise: compile with EngineKeyAliases.kt, LiveHistory.kt,
// AppleFiles.kt, android.jar and org.json. A JCEKS store in memory stands in for the Android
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
        eraseAppleDrafts(dir)
        check(dir.list()!!.sorted() == left.sorted())
        eraseAppleDrafts(dir)
        check(appleDrafts(null).isEmpty())
        // One that can't be deleted fails the sign-out rather than being left.
        dir.resolve("imessage-draft-$draft/held").run { parentFile.mkdir(); writeText("x") }
        check(runCatching { eraseAppleDrafts(dir) }.isFailure)
        // So does a folder that can't be read.
        check(runCatching { eraseAppleDrafts(dir.resolve("missing")) }.isFailure)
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
        )) {
            file.writeText("x")
            check(hasAppleData(dir)) { file.name }
            check(file.delete() && !hasAppleData(dir))
        }
        check(runCatching { hasAppleData(dir.resolve("missing")) }.isFailure)
    } finally {
        dir.deleteRecursively()
    }
    println("Sign-out erase checks passed")
}
