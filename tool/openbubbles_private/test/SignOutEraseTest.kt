package dev.petalnet.loom_ui_shell

import dev.petalcat.loom.openbubbles.EngineKeyAliases
import java.security.KeyStore
import javax.crypto.spec.SecretKeySpec

// Standalone JVM exercise: compile with EngineKeyAliases.kt, LiveHistory.kt,
// android.jar and org.json. A JCEKS store in memory stands in for the Android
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
    println("Sign-out erase checks passed")
}
