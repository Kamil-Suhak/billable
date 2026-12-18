package com.billable.widget_bridge

import android.content.Context
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Registers `com.billable.app/widget_sync` automatically via `GeneratedPluginRegistrant`
 * so headless background Flutter engines (such as Live Updates action handlers) can
 * update the Android home-screen widget without requiring `MainActivity` to be alive.
 *
 * When the app runs in the foreground, `MainActivity.configureFlutterEngine` attaches
 * its full channel handler afterward, superseding this minimal background handler.
 */
class BillableWidgetBridgePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var applicationContext: Context? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        applicationContext = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "syncWidgetStatus" -> {
                val context = applicationContext
                if (context == null) {
                    result.success(false)
                    return
                }
                val isClockedIn = call.argument<Boolean>("isClockedIn") ?: false
                val syncTime = call.argument<String?>("syncTime")
                try {
                    val receiverClass = Class.forName(WIDGET_RECEIVER_CLASS)
                    val syncMethod = receiverClass.getMethod(
                        "syncStatus",
                        Context::class.java,
                        Boolean::class.javaPrimitiveType,
                        String::class.java,
                    )
                    syncMethod.invoke(null, context, isClockedIn, syncTime)
                    result.success(true)
                } catch (e: Throwable) {
                    Log.w(TAG, "Failed to sync widget status from background engine", e)
                    result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        private const val TAG = "BillableWidgetBridge"
        private const val CHANNEL_NAME = "com.billable.app/widget_sync"
        private const val WIDGET_RECEIVER_CLASS = "com.billable.app.widget.WorkHoursWidgetReceiver"
    }
}
