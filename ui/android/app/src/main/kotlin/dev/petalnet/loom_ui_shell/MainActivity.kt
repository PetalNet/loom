package dev.petalnet.loom_ui_shell

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private val localIMessage = LocalIMessageChannel(this)
    private val engines = EnginePicker(this)
    private var picker: OpenBubblesPicker? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        localIMessage.register(flutterEngine)
        engines.register(flutterEngine.dartExecutor.binaryMessenger)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        HistoryStore(this, messenger)
        MediaDraftStore(this, messenger)
        picker = OpenBubblesPicker(this, messenger)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (engines.onActivityResult(requestCode, resultCode, data)) return
        if (picker?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        engines.detach()
        localIMessage.detach()
        picker?.close()
        picker = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
