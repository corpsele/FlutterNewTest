package com.example.flutternewtest

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.view.Surface
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

private const val TAG = "Transcoder"
private const val T = 10_000L

class Transcoder(
    private val input: String,
    private val output: String,
    private val maxHeight: Int,
    private val crf: Int,
    private val audioOnly: Boolean,
    private val mute: Boolean,
    private val startUs: Long,
    private val durationUs: Long?,
    private val onProgress: (Double) -> Unit
) {

    @Volatile private var canceled = false
    private val decDone = AtomicBoolean(false)
    private var renderer: SurfaceRenderer? = null
    private var frameThread: HandlerThread? = null

    fun cancel() {
        canceled = true
        try { renderer?.release() } catch (_: Throwable) {}
    }

    fun run(): Map<String, Any> {
        val outFile = File(output)
        outFile.parentFile?.mkdirs()
        if (outFile.exists()) outFile.delete()

        try {
            val meta = if (audioOnly) runAudioOnly() else runVideo()
            if (canceled) throw InterruptedException("canceled")
            return meta
        } catch (e: Throwable) {
            if (outFile.exists()) outFile.delete()
            throw e
        } finally {
            cleanup()
        }
    }

    private fun cleanup() {
        try { renderer?.release() } catch (_: Throwable) {}
        renderer = null
        frameThread?.quitSafely()
        frameThread = null
    }

    // ==================== 仅抽音频 ====================

    private fun runAudioOnly(): Map<String, Any> {
        val ex = MediaExtractor()
        ex.setDataSource(input)
        var aIdx = -1
        var fmt: MediaFormat? = null
        for (i in 0 until ex.trackCount) {
            val f = ex.getTrackFormat(i)
            val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("audio/")) { aIdx = i; fmt = f; break }
        }
        if (aIdx < 0 || fmt == null) {
            ex.release()
            throw IllegalStateException("该文件没有音频轨道")
        }
        ex.selectTrack(aIdx)
        if (startUs > 0) ex.seekTo(startUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)

        val mux = MediaMuxer(output, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val track = mux.addTrack(fmt)
        mux.start()

        val buf = ByteBuffer.allocate(256 * 1024)
        val info = MediaCodec.BufferInfo()
        var total = 0L
        try {
            while (!canceled) {
                val sz = ex.readSampleData(buf, 0)
                if (sz < 0) break
                val pts = ex.sampleTime
                if (durationUs != null && pts - startUs > durationUs) break
                info.offset = 0
                info.size = sz
                info.presentationTimeUs = (pts - startUs).coerceAtLeast(0)
                info.flags = if (ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0)
                    MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                mux.writeSampleData(track, buf, info)
                total += sz
                onProgress(0.5)
                ex.advance()
            }
        } finally {
            try { mux.stop() } catch (_: Throwable) {}
            try { mux.release() } catch (_: Throwable) {}
            ex.release()
        }
        onProgress(1.0)
        return mapOf(
            "path" to output,
            "width" to 0,
            "height" to 0,
            "durationMs" to 0,
            "sizeBytes" to outFileLength()
        )
    }

    // ==================== 视频（含压缩/去音轨/截取） ====================

    private fun runVideo(): Map<String, Any> {
        val ex = MediaExtractor()
        ex.setDataSource(input)

        var vIdx = -1
        var aIdx = -1
        var vFmt: MediaFormat? = null
        var aFmt: MediaFormat? = null
        for (i in 0 until ex.trackCount) {
            val f = ex.getTrackFormat(i)
            val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
            if (vIdx < 0 && mime.startsWith("video/")) { vIdx = i; vFmt = f }
            if (aIdx < 0 && mime.startsWith("audio/")) { aIdx = i; aFmt = f }
        }
        if (vIdx < 0 || vFmt == null) {
            ex.release()
            throw IllegalStateException("无视频轨道")
        }
        ex.selectTrack(vIdx)
        if (startUs > 0) ex.seekTo(startUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)

        val srcW = vFmt.getInteger(MediaFormat.KEY_WIDTH)
        val srcH = vFmt.getInteger(MediaFormat.KEY_HEIGHT)
        val rot = if (vFmt.containsKey("rotation-degrees"))
            vFmt.getInteger("rotation-degrees") else 0

        val dispW = if (rot == 90 || rot == 270) srcH else srcW
        val dispH = if (rot == 90 || rot == 270) srcW else srcH

        val shortSide = minOf(dispW, dispH)
        val scale = minOf(1.0, maxHeight.toDouble() / shortSide)
        var outW = (dispW * scale).roundToInt()
        var outH = (dispH * scale).roundToInt()
        if (outW % 2 == 1) outW += 1
        if (outH % 2 == 1) outH += 1
        outW = maxOf(outW, 2)
        outH = maxOf(outH, 2)

        // ---------- 编码器 ----------
        val encFmt = MediaFormat.createVideoFormat("video/avc", outW, outH).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, bitrateFor(outW, outH, crf))
            setInteger(MediaFormat.KEY_FRAME_RATE, 30)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
        }
        val enc = MediaCodec.createEncoderByType("video/avc")
        enc.configure(encFmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val encSurface = enc.createInputSurface()
        Log.d(TAG, "encSurface valid=${encSurface.isValid} hash=${System.identityHashCode(encSurface)}")
        enc.start()

        // ---------- 渲染器（主线程创建，解码线程使用） ----------
        val r = SurfaceRenderer(encSurface, srcW, srcH, rot, outW, outH)
        renderer = r


        // ---------- 解码器 ----------
        val dec = MediaCodec.createDecoderByType(
            vFmt.getString(MediaFormat.KEY_MIME) ?: "video/avc")
//        dec.configure(vFmt, r.inputSurface, null, 0)



        // ---------- 封装器 ----------
        val mux = MediaMuxer(output, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var vTrack = -1
        var aTrack = -1
        var muxStarted = false

        val aEx = if (!mute && aIdx >= 0 && aFmt != null) MediaExtractor().apply {
            setDataSource(input)
            selectTrack(aIdx)
            if (startUs > 0) seekTo(startUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
        } else null

        val total = if (durationUs != null) durationUs!!
        else (ex.getCachedDuration() - startUs).coerceAtLeast(1L)

        val decInfo = MediaCodec.BufferInfo()
        val encInfo = MediaCodec.BufferInfo()
        val aBuf = ByteBuffer.allocate(256 * 1024)
        val aInfo = MediaCodec.BufferInfo()
        var last = 0L
        var eosEnc = false

        try {
            var decOutCount = 0
            var renderCount = 0
            // ---------- 解码线程 ----------
            val decThread = Thread {
                r.start()
                dec.configure(vFmt, r.getInputSurface()!!, null, 0)
                dec.start()
                var inputDone = false
                try {
                    while (!canceled) {
                        if (!inputDone) {
                            val ii = dec.dequeueInputBuffer(T)
                            if (ii >= 0) {
                                val ib = dec.getInputBuffer(ii)!!
                                val sz = ex.readSampleData(ib, 0)
                                val pts = ex.sampleTime
                                if (sz < 0 || (durationUs != null && pts - startUs > durationUs)) {
                                    dec.queueInputBuffer(ii, 0, 0, 0,
                                        MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                    inputDone = true
                                } else {
                                    dec.queueInputBuffer(ii, 0, sz, pts, ex.sampleFlags)
                                    ex.advance()
                                }
                            }
                        }
                        val oi = dec.dequeueOutputBuffer(decInfo, T)
                        if (oi >= 0) {
                            val eos = decInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                            val pts = (decInfo.presentationTimeUs - startUs).coerceAtLeast(0)
                            last = pts
                            dec.releaseOutputBuffer(oi, !eos)
                            if (eos) { decDone.set(true); break }
                            decOutCount++
                            if (decOutCount % 30 == 1) Log.d(TAG, "dec out=$decOutCount pts=$pts")
                            r.renderFrame(decInfo.presentationTimeUs)
                            renderCount++
                            onProgress((pts.toDouble() / total).coerceIn(0.0, 0.99))
                        } else if (oi == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                            Log.d(TAG, "dec fmt ${dec.outputFormat}")
                        }
                    }
                } catch (e: Throwable) {
                    if (!canceled) Log.e(TAG, "decode", e)
                } finally {
                    decDone.set(true)
                    try { r.detachGl() } catch (_: Throwable) {}
                    Log.d(TAG, "decode thread end: decOut=$decOutCount render=$renderCount")
                }
                dec.stop()
                dec.release()
            }
            decThread.start()

            // ---------- 取编码输出 ----------
            while (!canceled) {
                val oi = enc.dequeueOutputBuffer(encInfo, T)
                when {
                    oi == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        vTrack = mux.addTrack(enc.outputFormat)
                        if (aEx != null && aFmt != null) aTrack = mux.addTrack(aFmt)
                        mux.start()
                        muxStarted = true
                    }
                    oi >= 0 -> {
                        val buf = enc.getOutputBuffer(oi)
                        val eos = encInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                        if (buf != null && encInfo.size > 0 && muxStarted &&
                            encInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                            buf.position(encInfo.offset)
                            buf.limit(encInfo.offset + encInfo.size)
                            if (vTrack >= 0) mux.writeSampleData(vTrack, buf, encInfo)
                        }
                        enc.releaseOutputBuffer(oi, false)
                        if (eos) { eosEnc = true; break }
                    }
                }
                // 音频同步写入
                if (muxStarted && aEx != null && aTrack >= 0) {
                    writeAudio(aEx, aBuf, aInfo, mux, aTrack)
                }
            }

            // ---------- 音频收尾 ----------
            if (muxStarted && aEx != null && aTrack >= 0 && !canceled) {
                while (true) {
                    val wrote = writeAudio(aEx, aBuf, aInfo, mux, aTrack)
                    if (!wrote) break
                }
            }

            decThread.join(3000)
        } finally {
            try { dec.stop() } catch (_: Throwable) {}
            try { dec.release() } catch (_: Throwable) {}
            try { enc.stop() } catch (_: Throwable) {}
            try { enc.release() } catch (_: Throwable) {}
            try { encSurface.release() } catch (_: Throwable) {}
            try { if (muxStarted) mux.stop() } catch (_: Throwable) {}
            try { mux.release() } catch (_: Throwable) {}
            try { ex.release() } catch (_: Throwable) {}
            try { aEx?.release() } catch (_: Throwable) {}
        }

        if (!eosEnc) throw IllegalStateException("编码未正常结束")
        onProgress(1.0)
        return mapOf(
            "path" to output,
            "width" to outW,
            "height" to outH,
            "durationMs" to (last / 1000).toInt(),
            "sizeBytes" to outFileLength()
        )
    }

    /** 写一帧音频，返回是否写了 */
    private fun writeAudio(
        ex: MediaExtractor, buf: ByteBuffer, info: MediaCodec.BufferInfo,
        mux: MediaMuxer, track: Int
    ): Boolean {
        if (canceled) return false
        val sz = ex.readSampleData(buf, 0)
        if (sz < 0) return false
        val pts = ex.sampleTime
        if (durationUs != null && pts - startUs > durationUs) return false
        info.offset = 0
        info.size = sz
        info.presentationTimeUs = (pts - startUs).coerceAtLeast(0)
        info.flags = if (ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0)
            MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
        mux.writeSampleData(track, buf, info)
        ex.advance()
        return true
    }

    private fun bitrateFor(w: Int, h: Int, crf: Int): Int {
        val base = when {
            crf <= 20 -> 6.0
            crf <= 24 -> 4.0
            crf <= 28 -> 2.5
            crf <= 32 -> 1.6
            else -> 1.0
        }
        val bps = (w.toLong() * h * 30 * base / 8).toLong()
        return bps.coerceIn(300_000L, 40_000_000L).toInt()
    }

    private fun outFileLength(): Long = try { File(output).length() } catch (_: Throwable) { 0L }
}