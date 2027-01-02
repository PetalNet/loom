package dev.petalnet.loom_ui_shell

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.telephony.TelephonyManager
import java.io.File
import java.net.URL
import java.util.concurrent.Executors
import javax.net.ssl.HttpsURLConnection
import org.json.JSONObject

/** Main-thread owner of Loom's optional cellular request. Only probes do I/O. */
internal class MobileFallback(
    private val app: Context,
    private val cm: ConnectivityManager,
    private val kick: () -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private val prefs = app.getSharedPreferences("loom_network", Context.MODE_PRIVATE)
    private val route = FallbackRoute().apply { enabled = prefs.getBoolean("fallback", false) }
    private var request: ConnectivityManager.NetworkCallback? = null
    private var cellular: Network? = null
    private var bound = false
    private var syncing = false
    private var failing = false
    private var wifi: Network? = runCatching { cm.activeNetwork }.getOrNull()
    private val deadline = Runnable { release() }

    var enabled: Boolean
        get() = route.enabled
        set(value) {
            prefs.edit().putBoolean("fallback", value).apply()
            route.enabled = value
            if (!value) release(0L) else checkRoute()
        }

    fun defaultChanged(network: Network?) {
        if (network != wifi) {
            wifi = network
            release(0L)
        } else if (request != null && !eligible(network)) {
            release()
        }
        checkRoute()
    }

    fun started() {
        syncing = true
        checkRoute()
    }

    private fun captive(network: Network): Boolean =
        cm.getNetworkCapabilities(network)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL) == true

    private fun checkRoute() {
        val current = wifi ?: return
        if (syncing && enabled && request == null && (failing || captive(current))) failed()
    }

    fun lost(network: Network) {
        if (wifi == network) defaultChanged(null)
    }

    fun synced() {
        syncing = true
        failing = false
        if (bound) main.removeCallbacks(deadline) else if (enabled) release(0L)
    }

    fun stop() {
        syncing = false
        failing = false
        release(0L)
    }

    private fun eligible(network: Network?): Boolean {
        if (network == null || !enabled) return false
        val caps = cm.getNetworkCapabilities(network) ?: return false
        return caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) &&
            cm.restrictBackgroundStatus != ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED
    }

    fun failed() {
        syncing = true
        if (bound && !failing) main.postDelayed(deadline, 90_000)
        failing = true
        val current = wifi ?: return
        if (!eligible(current) || !route.begin(current.networkHandle, SystemClock.elapsedRealtime())) return
        val attempt = route.generation
        main.postDelayed(deadline, 30_000)
        // A block page can answer anonymous checks while authenticated sync
        // stalls. Let sync itself confirm the new route.
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                main.post {
                    if (request !== this || !valid(attempt)) return@post
                    val home = if (Build.VERSION.SDK_INT >= 28) {
                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING)
                    } else {
                        runCatching { app.getSystemService(TelephonyManager::class.java)?.isNetworkRoaming == false }
                            .getOrDefault(false)
                    }
                    if (!home || !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) {
                        if (cellular == network) release()
                        return@post
                    }
                    if (cellular != null) return@post
                    cellular = network
                    if (cm.boundNetworkForProcess != null ||
                        !runCatching { cm.bindProcessToNetwork(network) }.getOrDefault(false)) {
                        release()
                        return@post
                    }
                    bound = true
                    main.removeCallbacks(deadline)
                    main.postDelayed(deadline, 90_000)
                    kick()
                    checkWifi(attempt)
                }
            }

            override fun onLost(network: Network) {
                main.post { if (request === this && cellular == network) release() }
            }
        }
        request = callback
        val spec = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_CELLULAR)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        runCatching { cm.requestNetwork(spec, callback) }.onFailure { release() }
    }

    private fun valid(attempt: Long): Boolean {
        if (!route.current(attempt, wifi?.networkHandle)) return false
        if (eligible(wifi)) return true
        release()
        return false
    }

    private fun checkWifi(attempt: Long) {
        main.postDelayed({
            val network = wifi ?: return@postDelayed
            if (valid(attempt)) {
                if (captive(network)) {
                    checkWifi(attempt)
                    return@postDelayed
                }
                probe(network, attempt) { reachable ->
                    if (reachable && !failing) release() else checkWifi(attempt)
                }
            }
        }, 60_000)
    }

    private fun release(delay: Long = 30_000L) {
        route.reset(SystemClock.elapsedRealtime() + delay)
        main.removeCallbacksAndMessages(null)
        val wasBound = bound
        if (wasBound) runCatching { cm.bindProcessToNetwork(null) }
        bound = false
        val old = request
        request = null
        cellular = null
        if (old != null) runCatching { cm.unregisterNetworkCallback(old) }
        if (wasBound) kick()
    }

    private fun probe(
        network: Network, attempt: Long,
        done: (Boolean) -> Unit,
    ) {
        io.execute {
            val url = runCatching {
                val file = File(app.filesDir, "loom/session.json")
                require(file.length() in 1..1048576L)
                val base = URL(JSONObject(file.readText()).getString("homeserver"))
                require(base.protocol == "https" && base.userInfo == null && base.host.isNotEmpty())
                URL(base, "/_matrix/client/v3/sync?timeout=0")
            }.getOrNull()
            val reachable = url != null && runCatching {
                val connection = network.openConnection(url) as HttpsURLConnection
                try {
                    connection.instanceFollowRedirects = false
                    connection.useCaches = false
                    connection.connectTimeout = 5000
                    connection.readTimeout = 5000
                    // No token, account ID or message. A Matrix authentication
                    // challenge proves this route reaches the actual sync API.
                    connection.responseCode == 401 && connection.errorStream?.bufferedReader()?.use {
                        val data = CharArray(4096)
                        var length = 0
                        while (length < data.size) {
                            val n = it.read(data, length, data.size - length)
                            if (n <= 0) break
                            length += n
                        }
                        length > 0 && JSONObject(String(data, 0, length)).optString("errcode") in
                            setOf("M_MISSING_TOKEN", "M_UNKNOWN_TOKEN")
                    } == true
                } finally {
                    connection.disconnect()
                }
            }.getOrDefault(false)
            main.post { if (valid(attempt)) done(reachable) }
        }
    }

    companion object {
        private val io = Executors.newSingleThreadExecutor()
    }
}
