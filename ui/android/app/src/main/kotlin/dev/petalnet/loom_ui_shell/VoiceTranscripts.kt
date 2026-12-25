package dev.petalnet.loom_ui_shell

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaDataSource
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileNotFoundException
import java.nio.ByteOrder
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * What on-device transcripts need from Android: a voice note decoded a little
 * at a time, encrypted storage, and how busy the phone is.
 */
class VoiceTranscripts(private val context: Context, messenger: BinaryMessenger) {
    private val folder = File(context.noBackupFilesDir, "voice-transcripts")
    private val decoders = HashMap<Int, Decoder>()
    private var last = 0

    private val channel = MethodChannel(
        messenger, "dev.petalnet.loom/voice_transcripts",
        StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
    )

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                synchronized(decoders) {
                    when (call.method) {
                        "open" -> {
                            val args = call.arguments as List<*>
                            // One note at a time; a restarted UI can leave one behind.
                            closeAll()
                            decoders[++last] = Decoder(args[0] as ByteArray, (args[1] as Number).toLong())
                            result.success(last)
                        }
                        "read" -> result.success(checkNotNull(decoders[call.arguments as Int]).read())
                        "close" -> {
                            decoders.remove(call.arguments as Int)?.close()
                            result.success(null)
                        }
                        "device" -> result.success(device())
                        "load" -> result.success(load(call.arguments as String))
                        "save" -> {
                            val args = call.arguments as List<*>
                            save(args[0] as String, args[1] as String)
                            result.success(null)
                        }
                        "any" -> result.success(!folder.list().isNullOrEmpty())
                        "clear" -> {
                            check(!folder.exists() || folder.deleteRecursively())
                            keyStore().deleteEntry(alias)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            } catch (_: Exception) {
                result.error("transcripts_unavailable", "Cannot do this with the voice note.", null)
            }
        }
    }

    fun detach() {
        channel.setMethodCallHandler(null)
        synchronized(decoders) { closeAll() }
    }

    private fun closeAll() {
        decoders.values.forEach { it.close() }
        decoders.clear()
    }

    private fun device(): Map<String, Any> {
        val battery = context.getSystemService(BatteryManager::class.java)
        val power = context.getSystemService(PowerManager::class.java)
        return mapOf(
            "heat" to if (Build.VERSION.SDK_INT >= 29) power.currentThermalStatus else 0,
            "battery" to battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY),
            "charging" to battery.isCharging,
            "saver" to power.isPowerSaveMode,
        )
    }

    private fun file(key: String): AtomicFile {
        require(Regex("[a-f0-9]{64}").matches(key))
        return AtomicFile(File(folder, key))
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun secret(create: Boolean): SecretKey {
        keyStore().getKey(alias, null)?.let { return it as SecretKey }
        check(create)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
        }.generateKey()
    }

    private fun save(key: String, text: String) {
        val target = file(key)
        check(folder.isDirectory || folder.mkdirs())
        val cipher = Cipher.getInstance(transform)
        cipher.init(Cipher.ENCRYPT_MODE, secret(create = true))
        cipher.updateAAD(key.toByteArray())
        check(cipher.iv.size == nonceSize)
        val out = target.startWrite()
        try {
            out.write(cipher.iv)
            out.write(cipher.doFinal(text.toByteArray()))
            target.finishWrite(out)
        } catch (e: Exception) {
            target.failWrite(out)
            throw e
        }
        val files = folder.listFiles() ?: return
        if (files.size > keep) files.sortedBy { it.lastModified() }.take(files.size - keep).forEach { it.delete() }
    }

    private fun load(key: String): String? {
        val bytes = try {
            file(key).readFully()
        } catch (_: FileNotFoundException) {
            return null
        }
        require(bytes.size > nonceSize)
        val cipher = Cipher.getInstance(transform)
        cipher.init(Cipher.DECRYPT_MODE, secret(create = false), GCMParameterSpec(128, bytes, 0, nonceSize))
        cipher.updateAAD(key.toByteArray())
        return String(cipher.doFinal(bytes, nonceSize, bytes.size - nonceSize))
    }

    /** Whatever audio this phone can play, as mono 16-bit samples from [fromMs]. */
    private class Decoder(audio: ByteArray, fromMs: Long) {
        private val extractor = MediaExtractor()
        private var codec: MediaCodec? = null
        private val info = MediaCodec.BufferInfo()
        private val fromUs = fromMs * 1000
        private var rate = 0
        private var channels = 0
        private var float = false
        private var fed = false
        private var ended = false

        init {
            try {
                extractor.setDataSource(object : MediaDataSource() {
                    override fun getSize() = audio.size.toLong()
                    override fun close() = Unit
                    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
                        if (position >= audio.size) return -1
                        val count = minOf(size.toLong(), audio.size - position).toInt()
                        System.arraycopy(audio, position.toInt(), buffer, offset, count)
                        return count
                    }
                })
                val track = (0 until extractor.trackCount).first {
                    extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("audio/")
                }
                val format = extractor.getTrackFormat(track)
                extractor.selectTrack(track)
                if (fromUs > 0) extractor.seekTo(fromUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                describe(format)
                codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!).apply {
                    configure(format, null, null, 0)
                    start()
                }
            } catch (e: Exception) {
                close()
                throw e
            }
        }

        private fun describe(format: MediaFormat) {
            rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            float = format.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                format.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
        }

        /** [rate, samples] for about a quarter of a second, or null at the end. */
        fun read(): List<Any>? {
            val codec = checkNotNull(codec)
            val out = ByteArrayOutputStream()
            val deadline = SystemClock.elapsedRealtime() + 10_000
            while (!ended && (rate == 0 || out.size() < rate / 2)) {
                check(SystemClock.elapsedRealtime() < deadline)
                if (!fed) {
                    val index = codec.dequeueInputBuffer(0)
                    if (index >= 0) {
                        val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
                        fed = size < 0
                        if (fed) codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        else {
                            codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val index = codec.dequeueOutputBuffer(info, 5_000)
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val before = rate
                    // What was read so far has the old rate.
                    if (out.size() > 0) {
                        val chunk = listOf<Any>(before, out.toByteArray())
                        describe(codec.outputFormat)
                        return chunk
                    }
                    describe(codec.outputFormat)
                } else if (index >= 0) {
                    mix(codec, index, out)
                    codec.releaseOutputBuffer(index, false)
                    ended = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                }
            }
            return if (out.size() == 0) null else listOf(rate, out.toByteArray())
        }

        private fun mix(codec: MediaCodec, index: Int, out: ByteArrayOutputStream) {
            if (info.size <= 0) return
            val buffer = codec.getOutputBuffer(index)!!.order(ByteOrder.nativeOrder())
            buffer.position(info.offset).limit(info.offset + info.size)
            val frames = info.size / (channels * if (float) 4 else 2)
            // A seek lands a little early; drop what comes before the mark.
            val early = (fromUs - info.presentationTimeUs) * rate / 1_000_000
            for (frame in 0 until frames) {
                var sum = 0f
                repeat(channels) { sum += if (float) buffer.getFloat() * 32767 else buffer.getShort().toFloat() }
                if (frame < early) continue
                val sample = (sum / channels).toInt().coerceIn(-32768, 32767)
                // Little-endian, like every Android phone.
                out.write(sample)
                out.write(sample shr 8)
            }
        }

        fun close() {
            runCatching { codec?.release() }
            runCatching { extractor.release() }
        }
    }

    private companion object {
        const val alias = "dev.petalnet.loom.voice.transcripts"
        const val transform = "AES/GCM/NoPadding"
        const val nonceSize = 12
        const val keep = 1000
    }
}
