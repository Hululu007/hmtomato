package com.hongmeng.fanqie

import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 网盘刮削前台服务桥（通道 fqapp/pan_scrape_foreground）：
 * Dart 侧 PanScrapeAutoBootstrap 在队列启停/进度时调
 * start/update/stop，本插件只转 intent。全部 fail-soft，
 * 服务起不来不反噬刮削本身。
 */
class PanScrapeForegroundPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private lateinit var channel: MethodChannel
    private lateinit var context: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "fqapp/pan_scrape_foreground")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "status") {
            val since = PanScrapeForegroundService.runningSinceMs
            result.success(mapOf("running" to (since > 0L), "sinceMs" to since))
            return
        }
        try {
            when (call.method) {
                "start" -> {
                    val intent = Intent(context, PanScrapeForegroundService::class.java).apply {
                        putExtra(
                            PanScrapeForegroundService.EXTRA_TEXT,
                            call.argument<String>("text") ?: "正在刮削网盘视频…"
                        )
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        ContextCompat.startForegroundService(context, intent)
                    } else {
                        context.startService(intent)
                    }
                }
                "update" -> {
                    val intent = Intent(context, PanScrapeForegroundService::class.java).apply {
                        action = PanScrapeForegroundService.ACTION_UPDATE
                        putExtra(
                            PanScrapeForegroundService.EXTRA_TEXT,
                            call.argument<String>("text") ?: ""
                        )
                        putExtra(
                            PanScrapeForegroundService.EXTRA_FRACTION,
                            call.argument<Double>("fraction") ?: -1.0
                        )
                    }
                    context.startService(intent)
                }
                "stop" -> {
                    val intent = Intent(context, PanScrapeForegroundService::class.java).apply {
                        action = PanScrapeForegroundService.ACTION_STOP
                        putExtra(
                            PanScrapeForegroundService.EXTRA_SUCCESS,
                            call.argument<Boolean>("success") ?: true
                        )
                        putExtra(
                            PanScrapeForegroundService.EXTRA_TEXT,
                            call.argument<String>("text") ?: ""
                        )
                    }
                    context.startService(intent)
                }
                else -> {
                    result.notImplemented()
                    return
                }
            }
        } catch (_: Throwable) {
            // fail-soft：前台服务承载失败不回错误给 Dart。
        }
        result.success(null)
    }
}
