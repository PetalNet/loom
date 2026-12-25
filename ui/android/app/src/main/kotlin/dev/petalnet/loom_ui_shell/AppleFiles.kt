package dev.petalnet.loom_ui_shell

import java.io.File
import org.json.JSONArray

/** Whether a draft belongs to the Apple login on this phone: its files, its
 * words, or messages still waiting to go out. Those have files and a key of
 * their own. Discarding the Matrix drafts leaves them alone, and signing out
 * of iMessage erases them with everything else of that login. */
internal fun isAppleDraft(scope: String): Boolean {
    val parts = JSONArray(scope)
    return parts.optString(0) == "loom.media.v1" &&
        parts.optString(1) in setOf("local:imessage", "local:imessage:text", "local:imessage:unsent") &&
        parts.optString(2).startsWith("local:imessage:")
}

/** The iMessage drafts among [names], counting one that was only half written
 * (.new) or half replaced (.bak). Matrix drafts start with "draft-". */
internal fun appleDrafts(names: Array<String>?): List<String> {
    val name = Regex("imessage-draft-[a-f0-9]{64}(\\.(new|bak))?")
    return names.orEmpty().filter(name::matches)
}

/** Deletes every iMessage draft in [directory], or fails so it can be tried
 * again. */
internal fun eraseAppleDrafts(directory: File) {
    for (name in appleDrafts(checkNotNull(directory.list()))) {
        val file = File(directory, name)
        check(file.delete() || !file.exists())
    }
}

/** Whether [directory] holds a sign-in, registration, messages, history or
 * drafts of an iMessage login. Only names are read. The imported engine and
 * the notification settings are not account data. */
internal fun hasAppleData(directory: File): Boolean {
    val names = checkNotNull(directory.list())
    return File(directory, "local-bridges/openbubbles").walk().any(File::isFile) ||
        liveScopes(names).isNotEmpty() ||
        appleDrafts(names).isNotEmpty() ||
        names.any { it in setOf("openbubbles-history", "openbubbles-history.bak", "openbubbles-history.new") }
}
