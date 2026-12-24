package dev.petalnet.loom_ui_shell

import android.app.ActivityManager
import android.app.NotificationManager
import android.content.Intent
import android.content.res.Configuration
import android.content.pm.ShortcutManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import dev.petalcat.loom.openbubbles.IMessageAlerts
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var localAlerts: MethodChannel? = null
    private var diagnostics: MethodChannel? = null
    private val localIMessage = LocalIMessageChannel(this)
    private val engines = EnginePicker(this)
    private val contacts = ContactImport(this)
    private var picker: OpenBubblesPicker? = null
    private var transcripts: VoiceTranscripts? = null
    private var wallpaper: WallpaperPalette? = null
    private var signIn: MethodChannel? = null
    // What the browser came back with while Dart was not listening.
    private var signInCallback: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Before Flutter reads the intent: the callback is not a route.
        takeSignIn(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        takeSignIn(intent)
        super.onNewIntent(intent)
    }

    /// The browser coming back from a sign-in (#255, browser_trip.dart).
    /// The URL carries a one-time code, so it goes to Dart once and is
    /// taken off the intent: it is never a Flutter route, never logged, and
    /// not delivered again when the activity is recreated.
    private fun takeSignIn(intent: Intent?) {
        val uri = intent?.data ?: return
        if (intent.action != Intent.ACTION_VIEW || uri.scheme != "io.github.petalnet.loom") return
        intent.data = null
        if (uri.path != "/signin") return
        val callback = uri.toString()
        val channel = signIn
        if (channel == null) {
            signInCallback = callback
            return
        }
        channel.invokeMethod("callback", callback, object : MethodChannel.Result {
            override fun success(result: Any?) {}
            override fun error(code: String, message: String?, details: Any?) {}
            override fun notImplemented() { signInCallback = callback }
        })
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        signIn = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.petalnet.loom/sign_in").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(signInCallback)
                    signInCallback = null
                } else {
                    result.notImplemented()
                }
            }
        }
        MatrixDelivery.register(this, flutterEngine)
        localIMessage.register(flutterEngine)
        engines.register(flutterEngine.dartExecutor.binaryMessenger)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        localAlerts = MethodChannel(messenger, "dev.petalnet.loom/imessage_alerts",
            StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method !in setOf("alertsSettings", "alertsConfigure", "alertsVisible")) {
                    result.notImplemented()
                } else {
                    try {
                        result.success(IMessageAlerts.run(applicationContext, call))
                    } catch (_: Exception) {
                        result.error("alerts_unavailable", "Cannot update local alerts.", null)
                    }
                }
            }
        }
        diagnostics = MethodChannel(messenger, "dev.petalnet.loom/alerts").also { channel ->
            channel.setMethodCallHandler { call, reply ->
                val app = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                when (call.method) {
                    "status" -> {
                        val notices = getSystemService(NotificationManager::class.java)
                        val messages = if (Build.VERSION.SDK_INT >= 26)
                            notices.getNotificationChannel("messages") else null
                        reply.success(mapOf(
                            "permission" to notices.areNotificationsEnabled(),
                            "channel" to messages?.let { it.importance != NotificationManager.IMPORTANCE_NONE },
                            "restricted" to if (Build.VERSION.SDK_INT >= 28)
                                getSystemService(ActivityManager::class.java).isBackgroundRestricted else null,
                            "optimized" to !getSystemService(PowerManager::class.java)
                                .isIgnoringBatteryOptimizations(packageName),
                        ))
                    }
                    "clearConversations" -> {
                        reply.success(runCatching {
                            if (Build.VERSION.SDK_INT >= 25) {
                                val shortcuts = getSystemService(ShortcutManager::class.java)
                                val ids = if (Build.VERSION.SDK_INT >= 30)
                                    shortcuts.getShortcuts(ShortcutManager.FLAG_MATCH_DYNAMIC or
                                        ShortcutManager.FLAG_MATCH_CACHED or ShortcutManager.FLAG_MATCH_PINNED)
                                else shortcuts.dynamicShortcuts + shortcuts.pinnedShortcuts
                                val rooms = ids.map { it.id }.filter { it.startsWith("!") }.distinct()
                                if (rooms.isNotEmpty()) {
                                    shortcuts.disableShortcuts(rooms)
                                    if (Build.VERSION.SDK_INT >= 30) shortcuts.removeLongLivedShortcuts(rooms)
                                    else shortcuts.removeDynamicShortcuts(rooms)
                                }
                            }
                            dev.petalnet.loom_conversations.LoomConversationsPlugin.clearShortcutCache()
                        }.isSuccess)
                    }
                    "notifications", "battery" -> {
                        val intent = when {
                            call.method == "battery" -> app
                            Build.VERSION.SDK_INT >= 26 -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            else -> app
                        }
                        reply.success(runCatching { startActivity(intent) }
                            .recoverCatching { startActivity(app) }.isSuccess)
                    }
                    else -> reply.notImplemented()
                }
            }
        }
        contacts.register(messenger)
        HistoryStore(this, messenger)
        MediaDraftStore(this, messenger)
        MediaThumbnails(messenger)
        transcripts = VoiceTranscripts(applicationContext, messenger)
        picker = OpenBubblesPicker(this, messenger)
        wallpaper = WallpaperPalette(this, messenger)
    }

    // The manifest's assetsPaths is a new wallpaper palette: without it
    // Android would restart Loom for one.
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        wallpaper?.refresh()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        if (contacts.onPermissionResult(requestCode)) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (engines.onActivityResult(requestCode, resultCode, data)) return
        if (picker?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        localAlerts?.setMethodCallHandler(null)
        localAlerts = null
        diagnostics?.setMethodCallHandler(null)
        diagnostics = null
        signIn?.setMethodCallHandler(null)
        signIn = null
        contacts.detach()
        engines.detach()
        MatrixDelivery.detach(flutterEngine)
        localIMessage.detach()
        transcripts?.detach()
        transcripts = null
        picker?.close()
        picker = null
        wallpaper?.detach()
        wallpaper = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
