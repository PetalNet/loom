package dev.petalcat.loom.openbubbles

import java.security.MessageDigest

/** The Android ID of a room's notification, as `notificationId` in push.dart
 * has it: the iMessage process and the app post to the same one. */
internal object NoticeIds {
    fun localRoom(hash: String): String {
        require(hash.matches(Regex("[a-f0-9]{64}")))
        return "!$hash:imessage.loom.localhost"
    }

    fun of(roomId: String): Int {
        val bytes = MessageDigest.getInstance("SHA-256").digest(roomId.toByteArray())
        var id = bytes[0].toInt() and 0x7f
        for (index in 1..3) id = (id shl 8) or (bytes[index].toInt() and 0xff)
        // The test notification's.
        return if (id == Int.MAX_VALUE) Int.MAX_VALUE - 1 else id
    }
}
