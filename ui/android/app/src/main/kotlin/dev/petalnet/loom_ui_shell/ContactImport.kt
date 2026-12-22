package dev.petalnet.loom_ui_shell

import android.Manifest.permission.READ_CONTACTS
import android.app.Activity
import android.content.ContentResolver
import android.content.pm.PackageManager
import android.os.CancellationSignal
import android.provider.ContactsContract.CommonDataKinds.Email
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.ContactsContract.CommonDataKinds.Photo
import android.provider.ContactsContract.Contacts
import android.provider.ContactsContract.Data
import android.telephony.PhoneNumberUtils
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/** One-way import of Android's aggregate contacts. The permission prompt is
 * only entered by an explicit read. A failed query never means an empty book. */
internal class ContactImport(private val activity: Activity) {
    private var channel: MethodChannel? = null
    private var pending: MethodChannel.Result? = null
    private var signal: CancellationSignal? = null

    private fun permitted() =
        activity.checkSelfPermission(READ_CONTACTS) == PackageManager.PERMISSION_GRANTED

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "dev.petalnet.loom/contacts").also {
            it.setMethodCallHandler { call, reply ->
                when (call.method) {
                    "permitted" -> reply.success(permitted())
                    "read" -> {
                        if (pending != null) {
                            reply.error("busy", "Contact import already running.", null)
                        } else {
                            pending = reply
                            if (permitted()) read(reply)
                            else activity.requestPermissions(arrayOf(READ_CONTACTS), REQUEST)
                        }
                    }
                    else -> reply.notImplemented()
                }
            }
        }
    }

    fun onPermissionResult(code: Int): Boolean {
        if (code != REQUEST) return false
        val reply = pending ?: return true
        if (permitted()) read(reply)
        else {
            pending = null
            reply.error("denied", "Contacts permission was not granted.", null)
        }
        return true
    }

    fun detach() {
        signal?.cancel()
        signal = null
        pending?.error("cancelled", "Contact import cancelled.", null)
        pending = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun read(reply: MethodChannel.Result) {
        val cancellation = CancellationSignal()
        signal = cancellation
        val resolver = activity.applicationContext.contentResolver
        thread(name = "Loom contact import") {
            val records = try {
                query(resolver, cancellation)
            } catch (_: Exception) {
                null
            }
            activity.runOnUiThread {
                if (pending !== reply) return@runOnUiThread
                pending = null
                signal = null
                when {
                    !permitted() -> reply.error("denied", "Contacts permission was revoked.", null)
                    records == null -> reply.error("unavailable", "Unable to read contacts.", null)
                    else -> reply.success(records)
                }
            }
        }
    }

    private class Card(val key: String, val name: String, val photoId: Long) {
        val handles = linkedSetOf<String>()
        var photo: String? = null
    }

    companion object {
        private const val REQUEST = 34052

        private fun query(resolver: ContentResolver, cancel: CancellationSignal): List<Map<String, Any>> {
            // Keep name-only contacts and use the aggregate lookup key across
            // imports. Numeric row IDs only join the cursors for this read.
            val cards = linkedMapOf<Long, Card>()
            checkNotNull(resolver.query(
                Contacts.CONTENT_URI,
                arrayOf(Contacts._ID, Contacts.LOOKUP_KEY, Contacts.DISPLAY_NAME_PRIMARY, Contacts.PHOTO_ID),
                null, null, Contacts.SORT_KEY_PRIMARY, cancel
            )).use { c ->
                while (c.moveToNext()) {
                    val key = c.getString(1)?.takeIf { it.isNotBlank() } ?: continue
                    cards[c.getLong(0)] = Card(key, c.getString(2).orEmpty(), c.getLong(3))
                }
            }
            // Phone.NUMBER and Email.ADDRESS are both Data.DATA1. Only
            // request those two data kinds, excluding notes and other fields.
            checkNotNull(resolver.query(
                Data.CONTENT_URI,
                arrayOf(Data.CONTACT_ID, Data.MIMETYPE, Data.DATA1, Phone.NORMALIZED_NUMBER),
                "${Data.MIMETYPE} IN (?,?)",
                arrayOf(Phone.CONTENT_ITEM_TYPE, Email.CONTENT_ITEM_TYPE), null, cancel
            )).use { c ->
                while (c.moveToNext()) {
                    val card = cards[c.getLong(0)] ?: continue
                    val raw = c.getString(2)?.trim().orEmpty()
                    if (raw.isEmpty()) continue
                    if (c.getString(1) == Phone.CONTENT_ITEM_TYPE) {
                        val number = c.getString(3)?.takeIf { it.isNotBlank() }
                            ?: PhoneNumberUtils.normalizeNumber(raw)
                        if (number.any { it.isDigit() }) card.handles.add("tel:$number")
                    } else {
                        card.handles.add("mailto:${raw.lowercase()}")
                    }
                }
            }
            // Only the selected thumbnail. Never read original photos or
            // forward raw contact IDs, account names or alternate images.
            if (cards.values.any { it.photoId > 0 }) {
                resolver.query(
                    Data.CONTENT_URI, arrayOf(Data.CONTACT_ID, Data._ID, Photo.PHOTO),
                    "${Data.MIMETYPE} = ?", arrayOf(Photo.CONTENT_ITEM_TYPE), null, cancel
                )?.use { c ->
                    while (c.moveToNext()) {
                        val card = cards[c.getLong(0)] ?: continue
                        if (card.photoId != c.getLong(1)) continue
                        val image = c.getBlob(2) ?: continue
                        if (image.isNotEmpty() && image.size <= 64 * 1024) {
                            card.photo = Base64.encodeToString(image, Base64.NO_WRAP)
                        }
                    }
                }
            }
            cancel.throwIfCanceled()
            return cards.values.map { card ->
                buildMap {
                    put("id", card.key)
                    put("name", card.name)
                    put("handles", card.handles.toList())
                    card.photo?.let { put("photo", it) }
                }
            }
        }
    }
}
