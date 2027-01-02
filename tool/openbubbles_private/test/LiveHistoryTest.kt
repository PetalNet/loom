package dev.petalnet.loom_ui_shell

import org.json.JSONArray
import org.json.JSONObject

// Standalone JVM exercise: compile with LiveHistory.kt, android.jar and org.json.
// Uses no Android device, Keystore, account or network.
private class FakeSnapshots : LiveSnapshots {
    val saved = mutableMapOf<String, String>()
    var writes = 0
    var fail = false
    override fun read(scope: String) = JSONArray(saved[scope] ?: "[]")
    override fun clear(scope: String) {
        check(!fail)
        saved.remove(scope)
    }
    override fun write(scope: String, rows: JSONArray) {
        check(!fail)
        writes++
        saved[scope] = rows.toString()
    }
}

fun main() {
    val dead = JSONObject().put("stage", "registered").put("lifecycle", "offline")
        .put("errorCode", "runtime_failed")
    check(dead.retireForRecovery())
    check(!dead.put("connected", true).retireForRecovery())
    check(!dead.put("connected", false).put("lifecycle", "connecting").retireForRecovery())
    check(!dead.put("lifecycle", "offline").put("challengeId", "sms").retireForRecovery())
    dead.remove("challengeId")
    check(!dead.put("errorCode", "registration_failed").retireForRecovery())
    check(dead.put("errorCode", "native_owner_restart_required").retireForRecovery())
    check(!dead.put("stage", "needs_login").retireForRecovery())
    val disk = FakeSnapshots()
    var history = LiveHistory(disk)
    for (phase in listOf("connecting", "recovering", "registering")) {
        val pending = JSONObject().put("connected", false).put("lifecycle", phase)
        val poll = JSONObject(history.merge("poll", pending.toString(), false))
        check(poll.renewingRegistration())
        check(!poll.put("errorCode", "registration_failed").renewingRegistration())
    }
    check(!JSONObject().put("lifecycle", "offline").renewingRegistration())
    val a = "1".repeat(32)
    val b = "2".repeat(32)
    val me = "mailto:me@example.test"
    val peer = "mailto:peer@example.test"
    val guid = "6437b884-320d-49e7-b18d-ed5e27b6e05e"
    fun reply(
        scope: String? = a, rows: List<JSONObject> = emptyList(), type: String = "poll",
        own: String = me, connected: Boolean = true
    ): JSONObject {
        val response = JSONObject().put("connected", connected).put("handles", JSONArray().put(own))
            .put("historyScope", scope).put("messages", JSONArray(rows)).put("password", "PRIVATE")
        return JSONObject(history.merge(type, response.toString(), false))
    }
    fun restored() = reply().getJSONArray("messages").getJSONObject(0)

    val row = JSONObject().put("sender", me).put("recipient", peer).put("mine", true)
        .put("id", guid).put("time", 123L).put("text", "hello").put("status", "sending")
        .put("password", "PRIVATE").put("actionable", true)
        .put("game", JSONObject().put("isLive", true).put("url", "invite").put("token", "PRIVATE"))
    reply(rows = listOf(row))
    reply(rows = listOf(row))
    check(disk.writes == 1)
    check("PRIVATE" !in disk.saved.getValue(a))
    history = LiveHistory(disk)
    val old = restored()
    check(old.getString("status") == "uncertain" && !old.getBoolean("actionable"))
    check(old.getJSONObject("game").length() == 3)
    check(reply(scope = b).getJSONArray("messages").length() == 0)
    check(reply(scope = null).getBoolean("historyUnavailable"))
    check(reply(own = peer).getJSONArray("messages").length() == 0)
    check(reply(connected = false, rows = listOf(row)).getJSONArray("messages").length() == 0)
    check(restored().getString("text") == "hello")

    row.put("text", "edited").put("edited", true).put("editCount", 2).put("status", "submitted")
        .put("reactions", JSONObject().put(peer, "heart"))
    reply(rows = listOf(row))
    history.disconnect()
    val edited = restored()
    check(edited.getJSONObject("reactions").getString(peer) == "heart" && edited.getInt("editCount") == 2)
    check(JSONArray(disk.saved.getValue(a)).length() == 1)
    row.put("receipt", "read").put("faceTimeInvitation", true)
    disk.fail = true
    check(reply(rows = listOf(row)).getBoolean("historyUnavailable"))
    disk.fail = false
    reply() // The transient failure recovers without another worker copy.
    history.disconnect()
    val recovered = restored()
    check(recovered.getString("receipt") == "read" && recovered.getBoolean("faceTimeInvitation"))
    row.put("receipt", "delivered")
    reply(rows = listOf(row))
    history.disconnect()
    check(restored().getString("receipt") == "read")

    // One delivered again, to a new worker, keeps the time it had.
    val time = row.getLong("time")
    row.put("time", time + 60000)
    val again = reply(rows = listOf(row)).getJSONArray("messages").getJSONObject(0)
    check(again.getLong("time") == time)
    history.disconnect()
    check(restored().getLong("time") == time)
    row.put("time", time)

    // An attachment keeps its description and opaque name, nothing else.
    val source = "loom-imessage:" + "a".repeat(32)
    val media = JSONObject().put("source", source).put("filename", "voice.caf")
        .put("mimetype", "audio/x-caf").put("size", 12).put("voice", true).put("xml", "PRIVATE")
    row.put("media", media)
    reply(rows = listOf(row))
    check("PRIVATE" !in disk.saved.getValue(a))
    history.disconnect()
    val note = restored().getJSONObject("media")
    check(note.getString("source") == source && note.getBoolean("voice") && note.length() == 5)
    media.put("source", "https://example.test")
    reply(rows = listOf(row))
    history.disconnect()
    check(!restored().has("media"))
    media.put("source", source)
    reply(rows = listOf(row))

    row.put("unsent", true)
    reply(rows = listOf(row))
    check(source !in disk.saved.getValue(a))
    check("hello" !in disk.saved.getValue(a) && "edited" !in disk.saved.getValue(a))
    history.disconnect()
    row.remove("unsent")
    val replay = reply(rows = listOf(row)).getJSONArray("messages").getJSONObject(0)
    check(replay.getBoolean("unsent") && replay.getString("text") == "Message unsent")

    val prior = JSONObject(row.toString()).put("restored", true).put("actionable", false)
    val fresh = JSONObject(prior.toString()).put("id", guid.replaceFirst("6", "5"))
    fun apply(vararg messages: JSONObject, scope: String = a): JSONObject {
        val response = JSONObject().put("connected", true).put("handles", JSONArray().put(me))
            .put("historyScope", a).put("messages", JSONArray())
            .put("cloudResult", JSONObject().put("scope", scope).put("complete", true)
                .put("rows", JSONArray(messages.toList())))
        return JSONObject(history.merge("cloud.apply", response.toString(), false))
    }
    check(apply(fresh, scope = b).getString("errorCode") == "cloud_inactive")
    disk.fail = true
    val failed = apply(fresh)
    check(failed.getString("errorCode") == "cloud_commit" && !failed.has("cloudResult"))
    disk.fail = false
    check(JSONArray(disk.saved.getValue(a)).length() == 1)
    val other = JSONObject(prior.toString()).put("recipient", "mailto:other@example.test")
    val restored = apply(prior, fresh, other)
    val counts = restored.getJSONObject("cloudResult")
    check(!counts.has("rows") && counts.getInt("duplicates") == 1)
    check(counts.getInt("applied") == 1 && counts.getInt("unresolved") == 1)
    check(restored.getBoolean("historyRestored") && restored.getJSONArray("messages").length() == 2)
    check("PRIVATE" !in disk.saved.getValue(a))
    check(apply(fresh).getJSONObject("cloudResult").getInt("applied") == 0)
    history.disconnect()
    val resumed = reply().getJSONArray("messages")
    check(resumed.getJSONObject(0).getBoolean("unsent"))
    check(resumed.getJSONObject(1).getBoolean("restored"))
    check(resumed.getJSONObject(1).getString("status") == "historical")
    check(!resumed.getJSONObject(1).getBoolean("actionable"))
    // A reply saved without the message it answers gets it from history, and
    // keeps it when the worker, which never knew, sends the row again.
    val answered = guid.replaceFirst("6", "4")
    val plain = JSONObject(row.toString()).put("id", guid.replaceFirst("6", "3")).put("text", "newer text")
    reply(rows = listOf(plain))
    val past = JSONObject(plain.toString()).put("restored", true).put("actionable", false)
        .put("text", "older text").put("replyTo", answered)
    val repaired = apply(past, JSONObject(prior.toString()).put("replyTo", answered))
    check(repaired.getJSONObject("cloudResult").getInt("linked") == 1)
    check(repaired.getJSONObject("cloudResult").getInt("applied") == 0)
    reply(rows = listOf(plain))
    history.disconnect()
    val linked = reply().getJSONArray("messages").let { all -> (0 until all.length()).map { all.getJSONObject(it) } }
    val kept = linked.single { it.getString("id") == plain.getString("id") }
    check(kept.getString("replyTo") == answered && kept.getString("text") == "newer text")
    check(linked.none { it.optBoolean("unsent") && it.has("replyTo") })
    check(apply(past).getJSONObject("cloudResult").getInt("linked") == 0)
    val before = JSONArray(disk.saved.getValue(a)).length()
    val oversized = Array(512) { i -> JSONObject(fresh.toString())
        .put("id", i.toString(16).padStart(8, '0') + guid.substring(8)).put("text", "a".repeat(16384)) }
    check(apply(*oversized).getString("errorCode") == "cloud_capacity")
    check(JSONArray(disk.saved.getValue(a)).length() == before)
    disk.fail = true
    check(reply(type = "clearHistory").getString("errorCode") == "history_unavailable")
    disk.fail = false
    reply(type = "clearHistory")
    history.disconnect()
    check(reply().getJSONArray("messages").length() == 0)

    // Multi-attachment rows keep every validated item and strip private fields.
    val secondSource = "loom-imessage:" + "b".repeat(32)
    val multiId = guid.replaceFirst("6", "7")
    val multi = JSONObject().put("sender", peer).put("recipient", me).put("mine", false)
        .put("id", multiId).put("time", 456L).put("text", "Two park photos").put("status", "received")
        .put("attachments", JSONArray()
            .put(JSONObject().put("source", source).put("filename", "cedar.jpg")
                .put("mimetype", "image/jpeg").put("size", 100).put("voice", false)
                .put("caption", "Two park photos").put("xml", "PRIVATE"))
            .put(JSONObject().put("source", "https://bad.example").put("filename", "bad.jpg")
                .put("mimetype", "image/jpeg").put("size", 50).put("voice", false))
            .put(JSONObject().put("source", secondSource).put("filename", "fern.jpg")
                .put("mimetype", "image/jpeg").put("size", 200).put("voice", false)))
        .put("unavailableAttachments", 1)
    reply(rows = listOf(multi))
    check("PRIVATE" !in disk.saved.getValue(a))
    history.disconnect()
    val restoredMulti = restored()
    val keptAtts = restoredMulti.getJSONArray("attachments")
    check(keptAtts.length() == 2)
    check(keptAtts.getJSONObject(0).getString("source") == source)
    check(keptAtts.getJSONObject(0).getString("caption") == "Two park photos")
    check(keptAtts.getJSONObject(1).getString("source") == secondSource)
    check(!keptAtts.getJSONObject(1).has("caption"))
    check(restoredMulti.getInt("unavailableAttachments") == 1)
    multi.put("unsent", true)
    reply(rows = listOf(multi))
    check(source !in disk.saved.getValue(a) && secondSource !in disk.saved.getValue(a))
    history.disconnect()
    val unsentMulti = restored()
    check(unsentMulti.getBoolean("unsent") && !unsentMulti.has("attachments") && !unsentMulti.has("unavailableAttachments"))

    println("Live history projection checks passed")
}
