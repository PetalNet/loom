package dev.petalnet.loom_ui_shell

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Process-wide Android `ConnectivityManager.NetworkCallback` monitor.
 * Notifies attached Flutter engines (`dev.petalnet.loom/network`) and wakes
 * background `MatrixDelivery` when connectivity transitions or returns.
 */
internal object NetworkMonitor {
    private const val CHANNEL = "dev.petalnet.loom/network"
    private val main = Handler(Looper.getMainLooper())
    private val channels = LinkedHashMap<FlutterEngine, MethodChannel>()
    private var appContext: Context? = null
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var tracker: NetworkTransitionTracker? = null

    fun attach(context: Context, engine: FlutterEngine) {
        val app = context.applicationContext
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channels[engine] = channel
        ensureStarted(app)
    }

    fun detach(engine: FlutterEngine) {
        channels.remove(engine)
        maybeStop()
    }

    fun ensureStarted(context: Context) {
        val app = context.applicationContext
        appContext = app
        if (callback != null) return
        val cm = app.getSystemService(ConnectivityManager::class.java) ?: return
        val current = runCatching { cm.activeNetwork }.getOrNull()
        val currentCaps = current?.let { runCatching { cm.getNetworkCapabilities(it) }.getOrNull() }
        val newTracker = NetworkTransitionTracker(
            initialNetwork = current?.networkHandle,
            initialTransports = transportsOf(currentCaps),
            initialUsable = isUsable(currentCaps),
            schedule = { delayMs, action ->
                val runnable = Runnable { action() }
                main.postDelayed(runnable, delayMs)
                ({ main.removeCallbacks(runnable) })
            },
            onEmit = { emit() },
        )
        val newCallback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                val id = network.networkHandle
                main.post { newTracker.onAvailable(id) }
            }

            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                val id = network.networkHandle
                val transports = transportsOf(caps)
                val usable = isUsable(caps)
                main.post { newTracker.onCapabilitiesChanged(id, transports, usable) }
            }

            override fun onLost(network: Network) {
                val id = network.networkHandle
                main.post { newTracker.onLost(id) }
            }
        }
        val registered = runCatching { cm.registerDefaultNetworkCallback(newCallback) }.isSuccess
        if (registered) {
            tracker = newTracker
            callback = newCallback
        } else {
            newTracker.dispose()
        }
    }

    fun maybeStop() {
        if (channels.isNotEmpty() || MatrixDelivery.needsRecovery()) return
        val cb = callback ?: return
        callback = null
        tracker?.dispose()
        tracker = null
        val cm = appContext?.getSystemService(ConnectivityManager::class.java)
        runCatching { cm?.unregisterNetworkCallback(cb) }
    }

    private fun emit() {
        routeNetworkChange(channels.values.toList()) { channel, kick ->
            runCatching { channel.invokeMethod("changed", kick) }
        }
        appContext?.let { MatrixDelivery.onNetworkRestored(it) }
    }

    private fun transportsOf(caps: NetworkCapabilities?): Int {
        if (caps == null) return 0
        var bits = 0
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) bits = bits or 1
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) bits = bits or 2
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) bits = bits or 4
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) bits = bits or 8
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_BLUETOOTH)) bits = bits or 16
        return bits
    }

    private fun isUsable(caps: NetworkCapabilities?): Boolean {
        if (caps == null) return false
        if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) return false
        if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) return false
        if (Build.VERSION.SDK_INT >= 28 &&
            !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_SUSPENDED)) {
            return false
        }
        return true
    }
}
