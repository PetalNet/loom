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

    row.put("unsent", true)
    reply(rows = listOf(row))
    check("hello" !in disk.saved.getValue(a) && "edited" !in disk.saved.getValue(a))
    history.disconnect()
    row.remove("unsent")
    val replay = reply(rows = listOf(row)).getJSONArray("messages").getJSONObject(0)
    check(replay.getBoolean("unsent") && replay.getString("text") == "Message unsent")

    disk.fail = true
    check(reply(type = "clearHistory").getString("errorCode") == "history_unavailable")
    disk.fail = false
    reply(type = "clearHistory")
    history.disconnect()
    check(reply().getJSONArray("messages").length() == 0)
    println("Live history projection checks passed")
}
