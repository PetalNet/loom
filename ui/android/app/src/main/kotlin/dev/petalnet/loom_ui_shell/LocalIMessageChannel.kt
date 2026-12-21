package dev.petalnet.loom_ui_shell

import android.app.Activity
import dev.petalcat.loom.bridges.openbubbles.OpenBubblesBroker
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CompletableFuture
import org.json.JSONObject

class LocalIMessageChannel(private val activity: Activity) {
    // One broker per application, including activity recreation. No references
    // to the old Activity are retained by the worker between requests.
    companion object {
        private var broker: OpenBubblesBroker? = null
    }
    private var channel: MethodChannel? = null

    fun register(flutterEngine: FlutterEngine) {
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "dev.petalnet.loom/local_imessage").also { endpoint ->
            endpoint.setMethodCallHandler { call, result ->
                val payload = call.arguments as? String
                if (call.method != "request" || payload == null || payload.length > 65536) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val stop = try {
                    JSONObject(payload).getString("type") == "stop"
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
                    if (stop || failure != null) {
                        // Release only after the broker observes termination.
                        // Never submit an ambiguous request a second time.
                        owner.stop().whenComplete { _, stopFailure ->
                            activity.runOnUiThread {
                                if (stopFailure != null || failure != null) {
                                    result.error("worker_unavailable", null, null)
                                } else result.success(value)
                            }
                        }
                    } else activity.runOnUiThread { result.success(value) }
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
