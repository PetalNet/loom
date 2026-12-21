package dev.petalcat.loom.openbubbles

import java.util.UUID

/** The original engine sees its own logical aliases, never Loom's other keys. */
internal class EngineKeyAliases(instanceId: String) {
    val instanceId: String = UUID.fromString(instanceId).toString().also {
        require(it == instanceId && it != "00000000-0000-0000-0000-000000000000") {
            "Invalid bridge instance"
        }
    }
    private val prefix = "loom.openbubbles.${this.instanceId}."

    fun physical(logical: String): String {
        require(logical.isNotEmpty() && logical.length <= 1024 && '\u0000' !in logical) {
            "Invalid engine key alias"
        }
        return prefix + logical
    }

    fun logical(physical: String): String? =
        physical.takeIf { it.startsWith(prefix) }?.removePrefix(prefix)
}
