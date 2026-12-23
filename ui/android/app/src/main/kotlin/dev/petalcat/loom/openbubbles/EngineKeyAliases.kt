package dev.petalcat.loom.openbubbles

import java.security.KeyStore
import java.util.UUID

/** The original engine sees its own logical aliases, never Loom's other keys. */
internal class EngineKeyAliases(instanceId: String) {
    companion object {
        private const val OWNED = "loom.openbubbles."

        /** Sign-out: every key the engine made, for whichever instance. A key
         * left behind would be found again, or refuse to be made again, when
         * the next login sets iMessage up under the same instance. */
        fun eraseAll(store: KeyStore) {
            store.aliases().toList().filter { it.startsWith(OWNED) }.forEach(store::deleteEntry)
            check(store.aliases().toList().none { it.startsWith(OWNED) })
        }
    }

    val instanceId: String = UUID.fromString(instanceId).toString().also {
        require(it == instanceId && it != "00000000-0000-0000-0000-000000000000") {
            "Invalid bridge instance"
        }
    }
    private val prefix = "$OWNED${this.instanceId}."

    fun physical(logical: String): String {
        require(logical.isNotEmpty() && logical.length <= 1024 && '\u0000' !in logical) {
            "Invalid engine key alias"
        }
        return prefix + logical
    }

    fun logical(physical: String): String? =
        physical.takeIf { it.startsWith(prefix) }?.removePrefix(prefix)
}
