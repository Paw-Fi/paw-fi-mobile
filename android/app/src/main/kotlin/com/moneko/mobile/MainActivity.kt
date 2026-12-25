package com.moneko.mobile

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.HapticFeedbackConstants
import androidx.core.view.WindowCompat
import androidx.fragment.app.Fragment
import androidx.fragment.app.FragmentManager
import io.flutter.embedding.android.FlutterFragment
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import es.antonborri.home_widget.HomeWidgetPlugin

class MainActivity : FlutterFragmentActivity() {

    private var configuredEngine: FlutterEngine? = null

    override fun getCachedEngineId(): String = NotificationCaptureRuntime.ENGINE_ID

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        ShareIntentPreparer.prepare(this, intent)
        // A restored FlutterFragment attaches in super.onCreate and reads the cache immediately.
        NotificationCaptureRuntime.getEngine(applicationContext)
        if (savedInstanceState != null) {
            supportFragmentManager.registerFragmentLifecycleCallbacks(
                restoreFlutterEngineOwnership, false,
            )
        }
        super.onCreate(savedInstanceState)
        supportFragmentManager.unregisterFragmentLifecycleCallbacks(restoreFlutterEngineOwnership)
        NotificationCaptureConfig(applicationContext).pruneExpiredPendingCaptures()
        WindowCompat.setDecorFitsSystemWindows(window, false)
    }

    internal val restoreFlutterEngineOwnership = object : FragmentManager.FragmentLifecycleCallbacks() {
        override fun onFragmentPreAttached(fm: FragmentManager, f: Fragment, context: Context) {
            // Fragments saved by older builds carried the new-engine destruction policy.
            if (f is FlutterFragment && f.cachedEngineId == null) {
                f.requireArguments().putAll(createFlutterFragment().requireArguments())
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        ShareIntentPreparer.prepare(this, intent)
        super.onNewIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // The process-owned engine already registered plugins in its constructor.
        AiAnalysisBackgroundBridge.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moneko/expense_haptics")
            .setMethodCallHandler { call, result ->
                val feedback = when (call.method) {
                    "success" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        HapticFeedbackConstants.CONFIRM
                    } else HapticFeedbackConstants.VIRTUAL_KEY
                    "warning" -> HapticFeedbackConstants.KEYBOARD_TAP
                    else -> {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                }
                if (hasWindowFocus()) window.decorView.performHapticFeedback(feedback)
                result.success(null)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moneko/widgets")
            .setMethodCallHandler { call, result ->
                val data = HomeWidgetPlugin.getData(applicationContext)
                try {
                    val args = call.arguments as? Map<*, *>
                    when (call.method) {
                        "synchronizeOwner" -> {
                            MonekoWidgetStore.synchronizeOwner(data, call.arguments as String)
                            result.success(null)
                        }
                        "eraseAccountData" -> {
                            val userId = call.arguments as String
                            NotificationCaptureConfig(applicationContext).run {
                                eraseSettings(userId)
                                erasePendingCaptures(userId)
                            }
                            MonekoWidgetStore.eraseAccount(data, userId)
                            result.success(null)
                        }
                        "configureRefresh" -> {
                            requireNotNull(args)
                            MonekoWidgetStore.configureRefresh(data, args["userId"] as String, args["context"] as String)
                            result.success(null)
                        }
                        "publishSnapshot" -> {
                            requireNotNull(args)
                            result.success(MonekoWidgetStore.publishForeground(
                                data, args["userId"] as String, args["key"] as String,
                                args["snapshot"] as String, args["currency"] as String))
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("WIDGET_STORAGE_FAILED", "Widget data could not be saved.", null)
                }
            }
        configuredEngine = flutterEngine
    }

    override fun onPostResume() {
        super.onPostResume()
        // Plugin attachment and Activity-only channels are ready before Dart builds UI.
        configuredEngine?.let { NotificationCaptureRuntime.onForegroundHostReady(it) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        configuredEngine = null
        AiAnalysisBackgroundBridge.detach(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moneko/expense_haptics")
            .setMethodCallHandler(null)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moneko/widgets")
            .setMethodCallHandler(null)
        // Capture callbacks, the startup latch and Dart's session owner outlive this host.
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
