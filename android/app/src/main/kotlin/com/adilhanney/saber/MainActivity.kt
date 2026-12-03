package io.github.canele452.personalinkvault

import android.os.Bundle
import android.view.WindowManager
import android.content.Intent
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.github.canele452.personalinkvault.office.EditorEvents
import io.github.canele452.personalinkvault.office.HwpEditorBridge
import io.github.canele452.personalinkvault.office.OfficeEngineBridge
import android.content.Intent.FLAG_ACTIVITY_NEW_TASK

class MainActivity: FlutterActivity() {
    private var officeBridge: OfficeEngineBridge? = null
    private var hwpEditorBridge: HwpEditorBridge? = null
    private var editorEvents: EditorEvents? = null
    private var cameraBridge: CameraBridge? = null
    private var clipboardBridge: ClipboardBridge? = null
    private var documentChannel: MethodChannel? = null
    private var starNoteSourceBridge: DocumentSourceBridge? = null
    private var officeSourceBridge: DocumentSourceBridge? = null
    private var obsidianFolderBridge: ObsidianFolderBridge? = null
    private var plannerBridge: PlannerBridge? = null
    private var handwritingBridge: HandwritingBridge? = null
    private var fullscreen = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        documentChannel = DocumentImportBridge.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "personal_ink_vault/system_bars")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setFullscreen" -> {
                        fullscreen = call.arguments == true
                        applySystemBars()
                        result.success(null)
                    }
                    // A recording keeps the screen on so the app does not leave the foreground and stop it.
                    "setKeepScreenOn" -> {
                        if (call.arguments == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        starNoteSourceBridge = DocumentSourceBridge(this, messenger, DocumentSourceBridge.Kind.STARNOTE)
        officeSourceBridge = DocumentSourceBridge(this, messenger, DocumentSourceBridge.Kind.OFFICE)
        obsidianFolderBridge = ObsidianFolderBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        plannerBridge = PlannerBridge(this, messenger)
        handwritingBridge = HandwritingBridge(messenger)
        clipboardBridge = ClipboardBridge(this, messenger)
        val bridge = OfficeEngineBridge(this)
        officeBridge = bridge
        val hwpEditor = HwpEditorBridge(this)
        hwpEditorBridge = hwpEditor
        // Editors stay open behind the app; what they report without a waiting Dart call arrives here.
        val editorEventsChannel = MethodChannel(messenger, "personal_ink_vault/office_editor_events")
        val events = object : EditorEvents {
            override fun left(sessionId: String) {
                runOnUiThread { editorEventsChannel.invokeMethod("editorLeft", mapOf("sessionId" to sessionId)) }
            }
            override fun finished(sessionId: String, status: String) {
                runOnUiThread {
                    editorEventsChannel.invokeMethod("editorFinished", mapOf("sessionId" to sessionId, "status" to status))
                }
            }
        }
        editorEvents = events
        bridge.setEditorEvents(events)
        hwpEditor.setEditorEvents(events)
        val camera = CameraBridge(this)
        cameraBridge = camera
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "personal_ink_vault/camera")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "capabilities" -> result.success(camera.capabilities())
                    "capture" -> camera.capture(object : CameraBridge.Completion {
                        override fun success(value: Map<String, Any>?) { result.success(value) }
                        override fun error(code: String, message: String) { result.error(code, message, null) }
                    })
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "personal_ink_vault/office_engine")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "capabilities" -> result.success(bridge.capabilities())
                    "hwpEdit" -> hwpEditor.edit(call.argument<String>("sourcePath"), call.argument<String>("sessionId"),
                        call.argument<String>("fileName"), call.argument<Boolean>("resume") == true,
                        object : HwpEditorBridge.Completion {
                            override fun success(value: Map<String, Any>) { result.success(value) }
                            override fun error(code: String, message: String) { result.error(code, message, null) }
                        })
                    "hwpShow", "hwpRequestClose" -> {
                        val completion = object : HwpEditorBridge.Completion {
                            override fun success(value: Map<String, Any>) { result.success(null) }
                            override fun error(code: String, message: String) { result.error(code, message, null) }
                        }
                        if (call.method == "hwpShow") hwpEditor.show(call.argument<String>("sessionId"), completion)
                        else hwpEditor.requestClose(call.argument<String>("sessionId"), completion)
                    }
                    "officeShow", "officeRequestClose", "officeDiscard" -> {
                        val completion = object : OfficeEngineBridge.Completion {
                            override fun success(value: Map<String, Any>) { result.success(null) }
                            override fun error(code: String, message: String) { result.error(code, message, null) }
                        }
                        val sessionId = call.argument<String>("sessionId")
                        when (call.method) {
                            "officeShow" -> bridge.show(sessionId, completion)
                            "officeRequestClose" -> bridge.requestClose(sessionId, completion)
                            else -> bridge.discardSession(sessionId, call.argument<String>("inputSourceSha256"), completion)
                        }
                    }
                    // Back at the library's first screen while an editor is open behind it: keep both.
                    "moveTaskToBack" -> result.success(moveTaskToBack(true))
                    "edit" -> bridge.edit(call.argument<String>("sourcePath"), call.argument<String>("sessionId"),
                        object : OfficeEngineBridge.Completion {
                            override fun success(value: Map<String, Any>) { result.success(value) }
                            override fun error(code: String, message: String) { result.error(code, message, null) }
                        })
                    "preview" -> bridge.preview(call.argument<String>("sourcePath"), call.argument<String>("sessionId"),
                        object : OfficeEngineBridge.Completion {
                            override fun success(value: Map<String, Any>) { result.success(value) }
                            override fun error(code: String, message: String) { result.error(code, message, null) }
                        })
                    "inspect" -> {
                        val arguments = call.arguments as? Map<*, *>
                        if (arguments == null || arguments.keys != setOf("sourcePath", "sessionId", "inputSourceSha256") ||
                            arguments["sourcePath"] !is String || arguments["sessionId"] !is String ||
                            arguments["inputSourceSha256"] !is String) {
                            result.error("invalid_request", "관측할 원본과 세션을 확인하세요.", null)
                        } else {
                            bridge.inspect(arguments["sourcePath"] as String, arguments["sessionId"] as String,
                                arguments["inputSourceSha256"] as String,
                                object : OfficeEngineBridge.Completion {
                                    override fun success(value: Map<String, Any>) { result.success(value) }
                                    override fun error(code: String, message: String) { result.error(code, message, null) }
                                })
                        }
                    }
                    "releasePreview" -> bridge.releasePreview(call.argument<String>("sessionId"),
                        object : OfficeEngineBridge.Completion {
                            override fun success(value: Map<String, Any>) { result.success(value) }
                            override fun error(code: String, message: String) { result.error(code, message, null) }
                        })
                    "convertLegacy" -> {
                        val arguments = call.arguments as? Map<*, *>
                        val sourcePath = arguments?.get("sourcePath") as? String
                        val sessionId = arguments?.get("sessionId") as? String
                        val inputHash = arguments?.get("inputSourceSha256") as? String
                        if (arguments?.keys != setOf("sourcePath", "sessionId", "inputSourceSha256") ||
                            sourcePath == null || sessionId == null || inputHash == null) {
                            result.error("invalid_request", "변환할 구형 문서 원본과 세션을 확인하세요.", null)
                        } else {
                            bridge.convertLegacy(sourcePath, sessionId, inputHash,
                                object : OfficeEngineBridge.Completion {
                                    override fun success(value: Map<String, Any>) { result.success(value) }
                                    override fun error(code: String, message: String) { result.error(code, message, null) }
                                })
                        }
                    }
                    "validateLegacySource" -> {
                        val arguments = call.arguments as? Map<*, *>
                        bridge.validateLegacySource(arguments?.get("sourcePath") as? String,
                            arguments?.get("format") as? String, arguments?.get("sourceSha256") as? String,
                            object : OfficeEngineBridge.Completion {
                                override fun success(value: Map<String, Any>) { result.success(value) }
                                override fun error(code: String, message: String) { result.error(code, message, null) }
                            })
                    }
                    "recover" -> bridge.recover(call.argument<String>("sessionId"), call.argument<String>("inputSourceSha256"),
                        object : OfficeEngineBridge.Completion {
                            override fun success(value: Map<String, Any>) { result.success(value) }
                            override fun error(code: String, message: String) { result.error(code, message, null) }
                        })
                    "resume" -> bridge.resume(call.argument<String>("sessionId"), call.argument<String>("inputSourceSha256"),
                        object : OfficeEngineBridge.Completion {
                            override fun success(value: Map<String, Any>) { result.success(value) }
                            override fun error(code: String, message: String) { result.error(code, message, null) }
                        })
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (obsidianFolderBridge?.handleActivityResult(requestCode, resultCode, data) == true) return
        if (starNoteSourceBridge?.handleActivityResult(requestCode, resultCode, data) == true) return
        if (officeSourceBridge?.handleActivityResult(requestCode, resultCode, data) == true) return
        if (cameraBridge?.handleActivityResult(requestCode, resultCode, data) == true) return
        if (officeBridge?.handleActivityResult(requestCode, resultCode, data) == true) return
        if (hwpEditorBridge?.handleActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        documentChannel?.let { DocumentImportBridge.detach(it) }
        documentChannel = null
        obsidianFolderBridge?.dispose()
        obsidianFolderBridge = null
        starNoteSourceBridge?.dispose()
        starNoteSourceBridge = null
        officeSourceBridge?.dispose()
        officeSourceBridge = null
        cameraBridge?.dispose()
        cameraBridge = null
        clipboardBridge?.dispose()
        clipboardBridge = null
        plannerBridge = null
        handwritingBridge?.close()
        handwritingBridge = null
        officeBridge?.dispose()
        officeBridge = null
        hwpEditorBridge = null
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val launch = intent
        val restarting = try {
            launch.getIntExtra("org.chromium.chrome.extra.TASK_ID", -1) == this.taskId
        } catch (_: RuntimeException) {
            false
        }
        if (restarting) {
            this.finish()
            launch.addFlags(FLAG_ACTIVITY_NEW_TASK)
            startActivity(launch)
        }
        // A widget or reminder notification started the app: Dart takes the screen to open once it is ready.
        if (savedInstanceState == null) PlannerBridge.targetOf(launch)?.let { PlannerBridge.launchTarget = it }
        val isDocument = DocumentImportBridge.handles(launch)
        if (isDocument) setIntent(Intent())
        super.onCreate(savedInstanceState)
        if (isDocument && !restarting && savedInstanceState == null) DocumentImportBridge.accept(this, launch)

        WindowCompat.setDecorFitsSystemWindows(window, false)

        val windowInsetsController = WindowCompat.getInsetsController(window, window.decorView)
        windowInsetsController.isAppearanceLightNavigationBars = true
        applySystemBars()
    }

    // The navigation bar stays hidden from launch; a swipe from the edge shows it for a moment.
    // The note's fullscreen button hides the status bar as well.
    private fun applySystemBars() {
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (fullscreen) {
            controller.hide(WindowInsetsCompat.Type.systemBars())
        } else {
            controller.show(WindowInsetsCompat.Type.statusBars())
            controller.hide(WindowInsetsCompat.Type.navigationBars())
        }
    }

    override fun onPostResume() {
        // FlutterActivity re-applies its own system UI flags here, so hide the bars after it.
        super.onPostResume()
        applySystemBars()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) applySystemBars()
    }

    override fun onResume() {
        super.onResume()
        documentChannel?.let { DocumentImportBridge.activate(it) }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (plannerBridge?.onPermissionResult(requestCode, grantResults) == true) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onNewIntent(intent: Intent) {
        val plannerTarget = PlannerBridge.targetOf(intent)
        if (plannerTarget != null) {
            // The app is already running: open the reminder or calendar over what is on screen.
            super.onNewIntent(Intent())
            val bridge = plannerBridge
            if (bridge != null) bridge.open(plannerTarget) else PlannerBridge.launchTarget = plannerTarget
            return
        }
        val leftSession = intent.getStringExtra("piv.editorLeft")
        if (leftSession != null) {
            // An editor sent the user back to the app's tabs; it stays open below this screen.
            super.onNewIntent(Intent())
            editorEvents?.left(leftSession)
            return
        }
        if (!DocumentImportBridge.handles(intent)) {
            super.onNewIntent(intent)
            return
        }
        val neutral = Intent()
        setIntent(neutral)
        super.onNewIntent(neutral)
        documentChannel?.let { DocumentImportBridge.activate(it) }
        DocumentImportBridge.accept(this, intent)
    }
}
