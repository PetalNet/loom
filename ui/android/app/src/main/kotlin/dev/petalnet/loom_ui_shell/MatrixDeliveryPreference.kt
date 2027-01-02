package dev.petalnet.loom_ui_shell

// A missing scope means no session has enrolled yet. Only an explicit user
// preference disables automatic enrollment, including after a fresh login.
internal data class MatrixDeliveryPreference(val scope: String?, val disabled: Boolean, val pinned: Boolean = false) {
    fun enroll(requested: String, automatic: Boolean, push: Boolean = false, battery: Boolean = false): MatrixDeliveryPreference? {
        if (automatic && disabled) return null
        if (scope != null && scope != requested) return null
        val keep = !battery && (!automatic || pinned)
        return MatrixDeliveryPreference(if (push && !keep) null else requested, false, keep)
    }

    fun stop(signOut: Boolean) = MatrixDeliveryPreference(null, disabled || !signOut)
}
