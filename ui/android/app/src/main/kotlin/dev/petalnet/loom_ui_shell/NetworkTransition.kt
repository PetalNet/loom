package dev.petalnet.loom_ui_shell

/**
 * Tracks default-network transitions and debounces rapid Wi-Fi <-> cellular
 * flapping so Loom kicks its `/sync` loop once per real connectivity change
 * without reacting to RSSI/bandwidth `onCapabilitiesChanged` noise.
 *
 * Pure Kotlin (no Android framework types) so JVM unit tests exercise it directly.
 */
internal class NetworkTransitionTracker(
    initialNetwork: Long? = null,
    initialTransports: Int = 0,
    initialUsable: Boolean = false,
    private val debounceMs: Long = DEFAULT_DEBOUNCE_MS,
    private val schedule: (Long, () -> Unit) -> () -> Unit,
    private val onEmit: () -> Unit,
) {
    companion object {
        const val DEFAULT_DEBOUNCE_MS = 500L
    }

    private var activeNetwork: Long? = initialNetwork
    private var activeTransports: Int = initialTransports
    private var activeUsable: Boolean = initialUsable
    private var pendingCancel: (() -> Unit)? = null
    private var disposed = false

    fun onAvailable(networkId: Long) {
        if (disposed) return
        // Ignore Android's immediate replay of the already-active network at
        // callback registration time.
        if (networkId == activeNetwork) return
        activeNetwork = networkId
        activeTransports = 0
        activeUsable = false
        scheduleEmit()
    }

    fun onCapabilitiesChanged(networkId: Long, transports: Int, usable: Boolean) {
        if (disposed) return
        if (networkId != activeNetwork) {
            activeNetwork = networkId
            activeTransports = transports
            activeUsable = usable
            scheduleEmit()
            return
        }
        val prevTransports = activeTransports
        val prevUsable = activeUsable
        activeTransports = transports
        activeUsable = usable
        val transportChanged = prevTransports != 0 && transports != 0 && transports != prevTransports
        val regainedUsability = !prevUsable && usable
        if (transportChanged || regainedUsability) {
            scheduleEmit()
        }
    }

    fun onLost(networkId: Long) {
        if (disposed) return
        // On Wi-Fi -> 5G handoff Android often fires onAvailable(5G) before
        // onLost(Wi-Fi). Never let a stale loss clear the new active network.
        if (networkId != activeNetwork) return
        activeNetwork = null
        activeTransports = 0
        activeUsable = false
        cancelPending()
    }

    fun dispose() {
        disposed = true
        cancelPending()
    }

    private fun scheduleEmit() {
        cancelPending()
        var cancelled = false
        val cancel = schedule(debounceMs) {
            if (!cancelled && !disposed) {
                pendingCancel = null
                onEmit()
            }
        }
        pendingCancel = {
            cancelled = true
            cancel()
        }
    }

    private fun cancelPending() {
        pendingCancel?.invoke()
        pendingCancel = null
    }
}

/**
 * Routes a connectivity change to all attached Flutter engines in this process.
 * Only the first engine receives `kick = true` so multiple engines sharing the
 * same Rust `LoomClient` do not double-cancel each other's immediate probe.
 */
internal fun <T> routeNetworkChange(targets: List<T>, dispatch: (target: T, kick: Boolean) -> Unit) {
    targets.forEachIndexed { index, target ->
        dispatch(target, index == 0)
    }
}

/** One cellular request per outage, shared by the UI and delivery engines. */
internal class FallbackRoute {
    var enabled = false
    var generation = 0L
        private set
    private var wifi: Long? = null
    private var retryAt = 0L

    fun begin(network: Long, now: Long): Boolean {
        if (!enabled || wifi != null || now < retryAt) return false
        wifi = network
        return true
    }

    fun current(attempt: Long, network: Long?): Boolean =
        enabled && generation == attempt && wifi != null && wifi == network

    fun reset(next: Long = 0L) {
        generation++
        wifi = null
        retryAt = next
    }
}
