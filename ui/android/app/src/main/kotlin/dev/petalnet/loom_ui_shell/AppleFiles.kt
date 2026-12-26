package dev.petalnet.loom_ui_shell

import dev.petalcat.loom.openbubbles.EngineKeyAliases
import java.io.File
import java.security.KeyStore
import org.json.JSONArray

/** Held for every read and write of a draft, Matrix's and iMessage's. */
internal val draftLock = Any()

/** The Keystore entry iMessage drafts are locked with. Matrix's is another. */
internal const val APPLE_DRAFT_KEY = "dev.petalnet.loom.media.v1.imessage"

/** Where the worker keeps the Apple sign-in, registration and media. */
private fun appleState(directory: File) = File(directory, "local-bridges/openbubbles")

/** Whether a draft belongs to the Apple login on this phone: its files, its
 * words, or messages still waiting to go out. Those have files and a key of
 * their own. Discarding the Matrix drafts leaves them alone, and signing out
 * of iMessage erases them with everything else of that login. */
internal fun isAppleDraft(scope: String): Boolean {
    val parts = JSONArray(scope)
    if (parts.optString(0) != "loom.media.v1") return false
    return parts.optString(2).endsWith(":imessage.loom.localhost") ||
        // From before these chats were Matrix rooms.
        parts.optString(1) in setOf("local:imessage", "local:imessage:text", "local:imessage:unsent") &&
        parts.optString(2).startsWith("local:imessage:")
}

/** The iMessage drafts among [names], counting one that was only half written
 * (.new) or half replaced (.bak). Matrix drafts start with "draft-". */
internal fun appleDrafts(names: Array<String>?): List<String> {
    val name = Regex("imessage-draft-[a-f0-9]{64}(\\.(new|bak))?")
    return names.orEmpty().filter(name::matches)
}

/** Deletes every iMessage draft in [directory], then their key in [keys]. The
 * next draft saved makes a fresh one. Fails if anything is left, so it can be
 * tried again. */
internal fun eraseAppleDrafts(directory: File, keys: KeyStore) = synchronized(draftLock) {
    for (name in appleDrafts(checkNotNull(directory.list()))) {
        val file = File(directory, name)
        check(file.delete() || !file.exists())
    }
    keys.deleteEntry(APPLE_DRAFT_KEY)
    check(!keys.containsAlias(APPLE_DRAFT_KEY))
}

/** Removes the Apple sign-in, registration and Mac identity, staged and live
 * history and media, every login's snapshot, unsent drafts, the contacts'
 * names for notifications, and the keys all of it was locked with. The
 * imported engine is not account data and stays.
 *
 * Fails if anything is left. Only files say that a login is still here
 * ([hasAppleData]), so each key goes before the last file, and the sign-out
 * can be tried again for as long as any of them remains. */
internal fun eraseAppleLogin(directory: File, keys: KeyStore) {
    EngineKeyAliases.eraseAll(keys)
    eraseChatKey(directory, keys)
    eraseLiveSnapshots(directory, keys)
    eraseAppleDrafts(directory, keys)
    for (suffix in listOf("", ".new", ".bak")) {
        val people = File(directory, "local-people.json$suffix")
        check(people.delete() || !people.exists())
    }
    val state = appleState(directory)
    state.deleteRecursively()
    check(!state.exists())
}

/** Whether [directory] holds a sign-in, registration, messages, history or
 * drafts of an iMessage login. Only names are read. The imported engine and
 * the notification settings are not account data. */
internal fun hasAppleData(directory: File): Boolean {
    val names = checkNotNull(directory.list())
    return appleState(directory).walk().any(File::isFile) ||
        liveScopes(names).isNotEmpty() ||
        appleDrafts(names).isNotEmpty() ||
        chatKeyFiles(directory).isNotEmpty() ||
        names.any { it in setOf("openbubbles-history", "openbubbles-history.bak", "openbubbles-history.new") }
}
