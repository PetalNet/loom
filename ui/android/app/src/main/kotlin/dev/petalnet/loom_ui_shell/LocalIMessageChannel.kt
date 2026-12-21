package dev.petalnet.loom_ui_shell

import android.app.Activity
import dev.petalcat.loom.bridges.openbubbles.OpenBubblesBroker
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executors
import org.json.JSONObject

class LocalIMessageChannel(private val activity: Activity) {
    // One broker per application, including activity recreation. No references
    // to the old Activity are retained by the worker between requests.
    companion object {
        private var broker: OpenBubblesBroker? = null
        private val io = Executors.newSingleThreadExecutor()
        private var history: LiveHistory? = null
    }
    private var channel: MethodChannel? = null

    fun register(flutterEngine: FlutterEngine) {
        var first = true // Confined to io. A new Flutter engine needs its own snapshot.
        val app = activity.applicationContext
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "dev.petalnet.loom/local_imessage").also { endpoint ->
            endpoint.setMethodCallHandler { call, result ->
                val payload = call.arguments as? String
                if (call.method != "request" || payload == null || payload.length > 65536) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val type = try {
                    JSONObject(payload).getString("type")
                } catch (_: Exception) {
                    result.error("invalid_request", null, null)
                    return@setMethodCallHandler
                }
                val owner = broker ?: OpenBubblesBroker(activity.applicationContext).also {
                    // This worker has no callback access to the Matrix store.
                    it.setCoreHandler {
                        CompletableFuture<String>().apply {
                            completeExceptionally(IllegalStateException("unsupported"))
                        }
                    }
                    broker = it
                }
                owner.request(payload, 120000L).whenComplete { value, failure ->
                    if (type == "stop" || failure != null) {
                        io.execute { history?.disconnect() }
                        // Release only after the broker observes termination.
                        // Never submit an ambiguous request a second time.
                        owner.stop().whenComplete { _, stopFailure ->
                            activity.runOnUiThread {
                                if (stopFailure != null || failure != null) {
                                    result.error("worker_unavailable", null, null)
                                } else result.success(value)
                            }
                        }
                    } else io.execute {
                        try {
                            val store = history ?: LiveHistory(AndroidLiveSnapshots(app)).also { history = it }
                            val response = store.merge(type, value, first)
                            first = false
                            activity.runOnUiThread { result.success(response) }
                        } catch (_: Exception) {
                            history?.disconnect()
                            activity.runOnUiThread { result.error("worker_unavailable", null, null) }
                        }
                    }
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
