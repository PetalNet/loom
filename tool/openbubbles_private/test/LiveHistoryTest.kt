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
    val disk = FakeSnapshots()
    var history = LiveHistory(disk)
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

    row.put("text", "edited").put("edited", true).put("status", "submitted")
        .put("reactions", JSONObject().put(peer, "heart"))
    reply(rows = listOf(row))
    history.disconnect()
    check(restored().getJSONObject("reactions").getString(peer) == "heart")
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
    val oversized = Array(512) { i -> JSONObject(fresh.toString())
        .put("id", i.toString(16).padStart(8, '0') + guid.substring(8)).put("text", "a".repeat(16384)) }
    check(apply(*oversized).getString("errorCode") == "cloud_capacity")
    check(JSONArray(disk.saved.getValue(a)).length() == 2)
    disk.fail = true
    check(reply(type = "clearHistory").getString("errorCode") == "history_unavailable")
    disk.fail = false
    reply(type = "clearHistory")
    history.disconnect()
    check(reply().getJSONArray("messages").length() == 0)
    println("Live history projection checks passed")
}
