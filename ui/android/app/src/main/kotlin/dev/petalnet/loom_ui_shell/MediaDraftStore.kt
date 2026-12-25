package dev.petalnet.loom_ui_shell

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/** Private, atomic snapshots. Neither filenames nor stored bytes contain room IDs. */
class MediaDraftStore(context: Context, messenger: BinaryMessenger) {
    private val directory = context.noBackupFilesDir
    private val files = DraftFiles(directory, ::keyStore, ::generate)

    init {
        MethodChannel(
            messenger, "dev.petalnet.loom/media_drafts",
            StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                synchronized(draftLock) {
                    when (call.method) {
                        "count", "discardAll" -> {
                            // One Matrix login per installation. iMessage files are not
                            // counted or touched here: its own sign-out erases them.
                            val pattern = Regex("draft-[a-f0-9]{64}(?:[.](?:new|bak))?")
                            val files = checkNotNull(directory.listFiles()).filter { pattern.matches(it.name) }
                            if (call.method == "discardAll") {
                                for (file in files) check(file.delete() || !file.exists())
                                keyStore().deleteEntry(DraftFiles.MATRIX_DRAFT_KEY)
                            }
                            result.success(files.size)
                        }
                        "load" -> result.success(files.load(call.arguments as String))
                        // "replace" saves over a draft that is damaged.
                        "save", "replace" -> {
                            val args = call.arguments as List<*>
                            files.save(args[0] as String, args[1] as ByteArray?, aside = call.method == "replace")
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            } catch (_: DamagedDraft) {
                result.error("draft_damaged", "This media draft can't be read again.", null)
            } catch (_: Exception) {
                result.error("draft_unavailable", "Cannot access media draft.", null)
            }
        }
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun generate(name: String): SecretKey =
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(name,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
        }.generateKey()
}
