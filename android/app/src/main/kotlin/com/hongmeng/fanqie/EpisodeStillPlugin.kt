package com.hongmeng.fanqie

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * 选集预览截帧桥（fqapp/episode_still）。
 *
 * 影视区有一部分站（老苹果 CMS、部分海阔规则站）目录里既没有每集图，也刮
 * 不到剧照，选集瓦片只能退回集号格——用户看到的就是一排数字。这里用系统
 * 自带的 MediaMetadataRetriever 把那一集的流打开、在片头附近截一帧，缩到
 * 360 宽压成 JPEG 交回 Dart，落到应用缓存目录当这一格的图。
 *
 * 口径照实：
 * - 只截「片头附近一帧」（默认时长 1/12 处，钳在 1–20 秒），不是逐帧抓，
 *   一部 100 集的剧也不会把流量打满；
 * - 取不到就回 null，绝不抛异常给 Dart——截帧只是更好看，不能挡选集；
 * - 固定 2 线程，Dart 侧另有并发闸，两边一起把同时开流数压住；
 * - HLS/MP4 由系统解复用支持，个别加密源或需要特殊头的源可能取不到，
 *   那种就保持集号格。
 */
class EpisodeStillPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var executor: java.util.concurrent.ExecutorService? = null
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // 每次挂载都重建线程池：卸载时会把池关掉，重挂不能用死池。
        executor = Executors.newFixedThreadPool(2)
        channel = MethodChannel(binding.binaryMessenger, "fqapp/episode_still").also { ch ->
            ch.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        executor?.shutdownNow()
        executor = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // Dart 侧先问一次，不支持的平台/系统版本就不排截帧任务。
            "supported" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.GINGERBREAD_MR1)
            "capture" -> {
                val url = call.argument<String>("url")
                if (url.isNullOrEmpty()) {
                    result.error("invalid_argument", "缺少取流地址", null)
                    return
                }
                val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                val atMs = (call.argument<Int>("atMs") ?: 0).toLong()
                val maxWidth = call.argument<Int>("maxWidth") ?: 360
                val pool = executor
                if (pool == null) {
                    result.error("detached", "截帧通道已卸载", null)
                    return
                }
                pool.execute {
                    val bytes = try {
                        capture(url, headers, atMs, maxWidth)
                    } catch (_: Throwable) {
                        null
                    }
                    main.post { result.success(bytes) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun capture(
        url: String,
        headers: Map<String, String>,
        atMs: Long,
        maxWidth: Int,
    ): ByteArray? {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(url, headers)
            var position = atMs
            if (position <= 0L) {
                val duration = retriever
                    .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                    ?.toLongOrNull() ?: 0L
                position = if (duration > 0L) {
                    (duration / 12).coerceIn(1_000L, 20_000L)
                } else {
                    3_000L
                }
            }
            var frame: Bitmap? = retriever.getFrameAtTime(
                position * 1000L,
                MediaMetadataRetriever.OPTION_CLOSEST,
            )
            if (frame == null) {
                // 片头附近解不出帧（流从关键帧才开始）就退到第一个同步帧。
                frame = retriever.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            }
            val bitmap = frame ?: return null
            val scaled = if (bitmap.width > maxWidth && maxWidth > 0) {
                val height = (bitmap.height * maxWidth / bitmap.width).coerceAtLeast(1)
                Bitmap.createScaledBitmap(bitmap, maxWidth, height, true)
            } else {
                bitmap
            }
            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, 78, out)
            if (scaled !== bitmap) scaled.recycle()
            bitmap.recycle()
            return out.toByteArray()
        } finally {
            try {
                retriever.release()
            } catch (_: Throwable) {
                // 老系统 release 会抛，忽略即可。
            }
        }
    }
}
