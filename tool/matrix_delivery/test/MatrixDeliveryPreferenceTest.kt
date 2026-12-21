package dev.petalnet.loom_ui_shell

// Standalone JVM checks. Compile with MatrixDeliveryService.kt and its Android
// compile classpath. The tests need no emulator, real login or network.
fun main() {
    val fresh = MatrixDeliveryPreference(null, false)
    val connected = checkNotNull(fresh.enroll("first", automatic = true))
    check(connected.scope == "first")
    check(connected.enroll("first", automatic = true) == connected)
    check(connected.enroll("other", automatic = true) == null)
    check(connected.enroll("other", automatic = false) == null)
    val signedOut = connected.stop(signOut = true)
    check(signedOut == fresh)
    check(signedOut.enroll("other", automatic = true)?.scope == "other")
    val disabled = connected.stop(signOut = false)
    check(disabled.scope == null)
    check(disabled.enroll("first", automatic = true) == null)
    check(disabled.stop(signOut = true).enroll("other", automatic = true) == null)
    check(disabled.enroll("first", automatic = false) == connected)
    println("Matrix delivery preference checks passed")
}
