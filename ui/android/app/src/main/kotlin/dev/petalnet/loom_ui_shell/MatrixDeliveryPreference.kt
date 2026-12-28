package dev.petalnet.loom_ui_shell

// A missing scope means no session has enrolled yet. Only an explicit user
// preference disables automatic enrollment, including after a fresh login.
internal data class MatrixDeliveryPreference(val scope: String?, val disabled: Boolean) {
    fun enroll(requested: String, automatic: Boolean): MatrixDeliveryPreference? {
        if (automatic && disabled) return null
        if (scope != null && scope != requested) return null
        return MatrixDeliveryPreference(requested, false)
    }

    fun stop(signOut: Boolean) = MatrixDeliveryPreference(null, disabled || !signOut)
}
