package dev.petalnet.loom_ui_shell

// Standalone JVM checks: ci.yml compiles this with NetworkTransition.kt.
fun main() {
    fallbackChecks()
    class FakeClock {
        private var now = 0L
        private val pending = mutableListOf<Pair<Long, () -> Unit>>()

        fun schedule(delayMs: Long, action: () -> Unit): () -> Unit {
            val entry = (now + delayMs) to action
            pending.add(entry)
            return { pending.remove(entry) }
        }

        fun advance(ms: Long) {
            now += ms
            while (true) {
                val next = pending.filter { it.first <= now }.minByOrNull { it.first } ?: break
                pending.remove(next)
                next.second()
            }
        }
    }

    // 1. Initial replay of the already-active network does not fire a kick,
    //    and RSSI/bandwidth onCapabilitiesChanged noise is ignored.
    run {
        val clock = FakeClock()
        var emits = 0
        val tracker = NetworkTransitionTracker(
            initialNetwork = 100L,
            initialTransports = 1,
            initialUsable = true,
            debounceMs = 500L,
            schedule = clock::schedule,
            onEmit = { emits++ },
        )
        tracker.onAvailable(100L)
        tracker.onCapabilitiesChanged(100L, transports = 1, usable = true)
        tracker.onCapabilitiesChanged(100L, transports = 1, usable = true)
        clock.advance(2_000L)
        check(emits == 0) { "expected 0 emits on startup/RSSI noise, got $emits" }
    }

    // 2. Wi-Fi -> 5G handoff (including stale onLost(Wi-Fi) after onAvailable(5G))
    //    debounces into a single emit.
    run {
        val clock = FakeClock()
        var emits = 0
        val tracker = NetworkTransitionTracker(
            initialNetwork = 100L,
            initialTransports = 1,
            initialUsable = true,
            debounceMs = 500L,
            schedule = clock::schedule,
            onEmit = { emits++ },
        )
        tracker.onAvailable(200L)
        clock.advance(100L)
        // Stale loss for old Wi-Fi must not cancel the pending 5G emit.
        tracker.onLost(100L)
        // Validation arrives for 5G, rescheduling debounce to +500ms.
        tracker.onCapabilitiesChanged(200L, transports = 2, usable = true)
        clock.advance(499L)
        check(emits == 0) { "emitted before debounce elapsed" }
        clock.advance(1L)
        check(emits == 1) { "expected 1 emit after Wi-Fi -> 5G handoff, got $emits" }
    }

    // 3. Rapid Wi-Fi -> 5G -> Wi-Fi flapping within 500ms coalesces into 1 emit.
    run {
        val clock = FakeClock()
        var emits = 0
        val tracker = NetworkTransitionTracker(
            initialNetwork = 100L,
            initialTransports = 1,
            initialUsable = true,
            debounceMs = 500L,
            schedule = clock::schedule,
            onEmit = { emits++ },
        )
        tracker.onAvailable(200L)
        clock.advance(200L)
        tracker.onAvailable(300L)
        clock.advance(300L)
        check(emits == 0) { "debounce did not reset on flapping" }
        clock.advance(200L)
        check(emits == 1) { "expected 1 coalesced emit, got $emits" }
    }

    // 4. Losing the active network cancels a pending emit; returning offline -> online
    //    (even on the same network handle) fires once.
    run {
        val clock = FakeClock()
        var emits = 0
        val tracker = NetworkTransitionTracker(
            initialNetwork = null,
            debounceMs = 500L,
            schedule = clock::schedule,
            onEmit = { emits++ },
        )
        tracker.onAvailable(100L)
        clock.advance(200L)
        tracker.onLost(100L)
        clock.advance(1_000L)
        check(emits == 0) { "emitted while offline" }
        tracker.onAvailable(100L)
        clock.advance(500L)
        check(emits == 1) { "expected emit on reconnect after loss, got $emits" }
    }

    // 5. Doze unsuspend / validation recovery on the same network fires once,
    //    while losing usability does not fire.
    run {
        val clock = FakeClock()
        var emits = 0
        val tracker = NetworkTransitionTracker(
            initialNetwork = 100L,
            initialTransports = 2,
            initialUsable = true,
            debounceMs = 500L,
            schedule = clock::schedule,
            onEmit = { emits++ },
        )
        tracker.onCapabilitiesChanged(100L, transports = 2, usable = false)
        clock.advance(1_000L)
        check(emits == 0) { "emitted when usability dropped" }
        tracker.onCapabilitiesChanged(100L, transports = 2, usable = true)
        clock.advance(500L)
        check(emits == 1) { "expected emit when usability returned, got $emits" }
    }

    // 6. Dual-engine routing sends kick=true only to the first engine.
    run {
        val delivered = mutableListOf<Pair<String, Boolean>>()
        routeNetworkChange(listOf("ui", "background")) { engine, kick ->
            delivered.add(engine to kick)
        }
        check(delivered == listOf("ui" to true, "background" to false)) {
            "unexpected routing: $delivered"
        }
    }

    println("Network transition debounce and routing checks passed")
}

private fun fallbackChecks() {
    val route = FallbackRoute()
    check(!route.begin(1L, 0L)) // opt-in
    route.enabled = true
    check(route.begin(1L, 0L))
    check(!route.begin(1L, 100L)) // another engine sees the same outage
    val old = route.generation
    route.reset()
    check(!route.current(old, 1L)) // a late probe after Wi-Fi changed
    check(route.begin(2L, 200L))
    check(!route.current(route.generation, 1L))
    val attempt = route.generation
    check(route.current(attempt, 2L))
    route.reset(30_000L)
    check(!route.begin(2L, 29_999L))
    check(route.begin(2L, 30_000L))
    route.enabled = false
    check(!route.current(route.generation, 2L))
    check(!route.begin(2L, 31_000L))
}
