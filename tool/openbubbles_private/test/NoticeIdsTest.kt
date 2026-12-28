package dev.petalcat.loom.openbubbles

private fun check(what: String, got: Any, want: Any) {
    if (got != want) throw AssertionError("$what: $got, not $want")
}

/** The same values as ui/test/imessage_notice_test.dart and push_test.dart. */
fun main() {
    val chat = NoticeIds.localRoom("ab".repeat(32))
    check("room", chat, "!" + "ab".repeat(32) + ":imessage.loom.localhost")
    check("chat ID", NoticeIds.of(chat), 1198560241)
    check("room ID", NoticeIds.of("!dm:beeper.local"), 88550622)
    check("bad hash", runCatching { NoticeIds.localRoom("+15550100") }.isFailure, true)
    println("NoticeIds: ok")
}
