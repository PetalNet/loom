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
    val directory = java.nio.file.Files.createTempDirectory("loom-delivery").toFile()
    val main = BackgroundDeliveryGate(directory)
    val worker = BackgroundDeliveryGate(directory)
    check(main.enabled() && worker.enabled())
    check(main.setEnabled(true))
    // Model another process committing/removing the marker. Only Android
    // provides AtomicFile, so JVM tests exercise uncached reads directly.
    val marker = directory.resolve("background-delivery-disabled")
    check(marker.createNewFile())
    check(!main.enabled() && !worker.enabled())
    check(main.setEnabled(false))
    check(BackgroundDeliveryGate(directory).enabled() == false)
    check(marker.delete())
    check(main.enabled() && worker.enabled())
    check(directory.delete())
    check(!main.enabled())
    println("Matrix delivery preference and master gate checks passed")
}
