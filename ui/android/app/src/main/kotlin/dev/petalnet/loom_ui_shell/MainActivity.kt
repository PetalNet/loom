package dev.petalnet.loom_ui_shell

import android.app.ActivityManager
import android.app.NotificationManager
import android.content.Intent
import android.content.res.Configuration
import android.media.AudioManager
import android.content.pm.ShortcutManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import android.view.WindowManager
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
    private val shares = IncomingShares()
    private var clipboardImages: ClipboardImages? = null
    private var signIn: MethodChannel? = null
    private var screen: MethodChannel? = null
    // Whether Dart is waiting for the browser. The sign-in itself waits in
    // this process, so there is nothing to keep a callback for otherwise.
    private var awaitingSignIn = false
    // The chat of a tapped iMessage notification, until Dart asks for it.
    // Written on the main thread, read on the alerts channel's.
    @Volatile private var tappedChat: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        if (savedInstanceState == null) shares.offer(intent)
        // Before Flutter reads the intent: the callback is not a route.
        takeSignIn(intent)
        takeTappedChat(intent)
        super.onCreate(savedInstanceState)
        settleKeyboard()
    }

    /// Flutter can keep the keyboard's height after the keyboard is gone: an
    /// animation that ends after coming back to the app hands it the insets
    /// from before (flutter/flutter#197777). Asking for the current ones once
    /// the animation is over puts the page back to full height.
    private fun settleKeyboard() {
        if (Build.VERSION.SDK_INT < 30) return
        val root = window.decorView
        root.setWindowInsetsAnimationCallback(
            object : WindowInsetsAnimation.Callback(DISPATCH_MODE_CONTINUE_ON_SUBTREE) {
                override fun onProgress(insets: WindowInsets, running: List<WindowInsetsAnimation>) = insets

                override fun onEnd(animation: WindowInsetsAnimation) {
                    if (animation.typeMask and WindowInsets.Type.ime() != 0) root.post { root.requestApplyInsets() }
                }
            },
        )
    }

    override fun onPostResume() {
        super.onPostResume()
        window.decorView.requestApplyInsets()
    }

    override fun onNewIntent(intent: Intent) {
        shares.offer(intent)
        takeSignIn(intent)
        takeTappedChat(intent)
        super.onNewIntent(intent)
    }

    private fun takeTappedChat(intent: Intent?) {
        if (intent?.action != IMessageAlerts.ACTION) return
        // Opened again from Recents, the old intent comes back.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            intent.getStringExtra(IMessageAlerts.ROOM)?.let { tappedChat = it }
        }
        intent.removeExtra(IMessageAlerts.ROOM)
    }

    /// The browser coming back from a sign-in (#255, browser_trip.dart).
    /// The URL carries a one-time code, so it is taken off the intent
    /// whatever happens next: it is never a Flutter route and never logged.
    /// Any app can send one. It reaches Dart only while a sign-in waits, and
    /// the core takes it only with the state that sign-in sent out.
    private fun takeSignIn(intent: Intent?) {
        if (intent == null) return
        val uri = intent.data ?: return
        if (uri.scheme != signInScheme()) return
        intent.data = null
        if (!awaitingSignIn || intent.action != Intent.ACTION_VIEW) return
        if (!uri.isHierarchical || !uri.authority.isNullOrEmpty() || uri.path != "/signin") return
        signIn?.invokeMethod("callback", uri.toString())
    }

    /// The scheme the manifest gives this build: "Loom Test" has its own.
    private fun signInScheme(): String =
        if (packageName.endsWith(".test")) "io.github.petalnet.loom.test" else "io.github.petalnet.loom"

    // Music and the like pause while the microphone is on. Losing the focus
    // again, as to a spoken direction, does not stop the recording: the
    // recorder's own focus handling would pause it without a word.
    private val others = AudioManager.OnAudioFocusChangeListener {}

    @Suppress("DEPRECATION")
    private fun quietOthers(on: Boolean) {
        val audio = getSystemService(AudioManager::class.java)
        if (on) audio.requestAudioFocus(others, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        else audio.abandonAudioFocus(others)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shares.attach(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        Haptics.listen(this, flutterEngine.dartExecutor.binaryMessenger)
        signIn = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.petalnet.loom/sign_in").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "await") {
                    awaitingSignIn = call.arguments == true
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        }
        // While the microphone is on (keep_awake.dart).
        screen = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.petalnet.loom/screen").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "keepOn") {
                    val on = call.arguments == true
                    if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    quietOthers(on)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        }
        MatrixDelivery.register(this, flutterEngine)
        ScheduledWake.register(applicationContext, flutterEngine)
        NetworkMonitor.attach(applicationContext, flutterEngine)
        localIMessage.register(flutterEngine)
        engines.register(flutterEngine.dartExecutor.binaryMessenger)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        localAlerts = MethodChannel(messenger, "dev.petalnet.loom/imessage_alerts",
            StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "alertsTapped") {
                    result.success(tappedChat)
                    tappedChat = null
                } else if (call.method !in setOf("alertsSettings", "alertsConfigure", "alertsPeople", "alertsVisible")) {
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
        clipboardImages = ClipboardImages(applicationContext, messenger)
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
        shares.detach()
        localAlerts?.setMethodCallHandler(null)
        localAlerts = null
        diagnostics?.setMethodCallHandler(null)
        diagnostics = null
        signIn?.setMethodCallHandler(null)
        signIn = null
        awaitingSignIn = false
        screen?.setMethodCallHandler(null)
        screen = null
        contacts.detach()
        engines.detach()
        ScheduledWake.detach(flutterEngine)
        MatrixDelivery.detach(flutterEngine)
        NetworkMonitor.detach(flutterEngine)
        localIMessage.detach()
        transcripts?.detach()
        transcripts = null
        picker?.close()
        picker = null
        wallpaper?.detach()
        wallpaper = null
        clipboardImages?.detach()
        clipboardImages = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
