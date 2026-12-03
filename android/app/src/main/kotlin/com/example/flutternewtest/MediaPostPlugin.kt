package com.example.flutternewtest

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MediaPostPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private lateinit var appContext: android.content.Context
    private lateinit var methodChannel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private var eventSink: EventChannel.EventSink? = null
    private var job: Transcoder? = null
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, "media_post")
        eventChannel = EventChannel(binding.binaryMessenger, "media_post/progress")
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        job?.cancel()
        job = null
        eventSink = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun emit(p: Double) {
        main.post {
            try {
                eventSink?.success(mapOf("taskId" to "android", "progress" to p))
            } catch (e: Throwable) {
                Log.w("MeidaPost", "emit failed", e)
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "compress" -> handleCompress(call, result)
            "cancel" -> {
                job?.cancel()
                job = null
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun handleCompress(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        if (args == null) {
            result.error("ARG", "参数为空", null)
            return
        }

        val input = args["inputPath"] as? String
        val output = args["outputPath"] as? String
        if (input == null || output == null) {
            result.error("ARG", "inputPath/outputPath 缺失", null)
            return
        }
        if (!File(input).exists()) {
            result.error("NO_FILE", "输入文件不存在: $input", null)
            return
        }
        if (job != null) {
            result.error("BUSY", "已有任务在执行，请先 cancel", null)
            return
        }

        val maxHeight = (args["maxHeight"] as? Number)?.toInt() ?: 720
        val crf = (args["crf"] as? Number)?.toInt() ?: 26
        val audioOnly = (args["audioOnly"] as? Boolean) ?: false
        val mute = (args["mute"] as? Boolean) ?: false
        val startSec = (args["startSec"] as? Number)?.toDouble() ?: 0.0
        val durSec = (args["durationSec"] as? Number)?.toDouble()

        val t = Transcoder(
            input = input,
            output = output,
            maxHeight = maxHeight,
            crf = crf,
            audioOnly = audioOnly,
            mute = mute,
            startUs = (startSec * 1_000_000).toLong(),
            durationUs = durSec?.let { (it * 1_000_000).toLong() },
            onProgress = { emit(it) }
        )
        job = t

        Thread({
            try {
                val meta = t.run()
                main.post { result.success(meta) }
            } catch (e: InterruptedException) {
                main.post { result.error("CANCEL", "已取消", null) }
            } catch (e: Throwable) {
                Log.e("MeidaPost", "transcode failed", e)
                main.post {
                    result.error("TRANSCODE", e.message ?: "转码失败", Log.getStackTraceString(e))
                }
            } finally {
                if (job === t) job = null
            }
        }, "meida-post-transcode").start()
    }
}