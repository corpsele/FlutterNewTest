import 'dart:io';
import 'package:ffmpeg_kit_flutter_new_full/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_full/return_code.dart';
import 'package:path_provider/path_provider.dart';

class VideoTool {
  static Future<String> get _tempDir async =>
      (await getTemporaryDirectory()).path;

  static String _out(String name) =>
      '${_tempDirResult!.path}/$name';

  static Directory? _tempDirResult;
  static Future<void> init() async {
    _tempDirResult = await getTemporaryDirectory();
  }

  /// 统一执行 + 结果判断
  static Future<bool> _run(List<String> args) async {
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    return ReturnCode.isSuccess(rc);
  }

  /// 1) 任意格式 → 压缩为 MP4（H.264 + AAC）
  /// [maxHeight] 传 720/1080，null 表示不改分辨率
  static Future<String?> compressToMp4({
    required String inputPath,
    int crf = 26,
    String preset = 'veryfast',
    int? maxHeight,
    int audioBitrate = 128,
  }) async {
    await init();
    final output = _out('compressed_${DateTime.now().millisecondsSinceEpoch}.mp4');

    final vf = maxHeight != null
        ? ['-vf', 'scale=-2:$maxHeight']
        : <String>[];

    final ok = await _run([
      '-i', inputPath,
      ...vf,
      '-c:v', 'libx264',
      '-crf', '$crf',
      '-preset', preset,
      '-pix_fmt', 'yuv420p',
      '-c:a', 'aac',
      '-b:a', '${audioBitrate}k',
      '-movflags', '+faststart',
      '-map_metadata', '0',   // 保留旋转等元数据，竖屏不变横
      '-y', output,
    ]);
    return ok ? output : null;
  }

  /// 2a) 抽音频（保留原编码，最快）
  static Future<String?> extractAudioRaw(String inputPath) async {
    await init();
    final output = _out('audio_${DateTime.now().millisecondsSinceEpoch}.aac');
    final ok = await _run([
      '-i', inputPath,
      '-map', '0:a:0',   // 精确选第一路音频，避免多选流错乱
      '-vn',
      '-c:a', 'copy',
      '-y', output,
    ]);
    return ok ? output : null;
  }

  /// 2b) 抽音频转 MP3
  static Future<String?> extractAudioMp3(String inputPath, {int bitrate = 192}) async {
    await init();
    final output = _out('audio_${DateTime.now().millisecondsSinceEpoch}.mp3');
    final ok = await _run([
      '-i', inputPath,
      '-map', '0:a:0',
      '-vn',
      '-c:a', 'libmp3lame',
      '-b:a', '${bitrate}k',
      '-y', output,
    ]);
    return ok ? output : null;
  }

  /// 2c) 去音轨，只留画面（重封装，不重编码）
  static Future<String?> muteVideo(String inputPath) async {
    await init();
    final output = _out('muted_${DateTime.now().millisecondsSinceEpoch}.mp4');
    final ok = await _run([
      '-i', inputPath,
      '-map', '0:v:0',
      '-an',
      '-c:v', 'copy',
      '-y', output,
    ]);
    return ok ? output : null;
  }

  /// 3) 按时间截取 + 压缩为 MP4（帧精确）
  /// [startSec] 起始秒，[durationSec] 时长秒
  static Future<String?> trimAndCompress({
    required String inputPath,
    required double startSec,
    required double durationSec,
    int crf = 26,
    int? maxHeight,
  }) async {
    await init();
    final output = _out('trim_${DateTime.now().millisecondsSinceEpoch}.mp4');

    // -ss 放在 -i 前 = 快速定位；因为要重编码，帧精确由输出侧重编码保证
    final vf = maxHeight != null ? ['-vf', 'scale=-2:$maxHeight'] : <String>[];

    final ok = await _run([
      '-ss', '${startSec.toStringAsFixed(3)}',
      '-i', inputPath,
      '-t', '${durationSec.toStringAsFixed(3)}',
      ...vf,
      '-c:v', 'libx264',
      '-crf', '$crf',
      '-preset', 'veryfast',
      '-pix_fmt', 'yuv420p',
      '-c:a', 'aac',
      '-b:a', '128k',
      '-movflags', '+faststart',
      '-avoid_negative_ts', 'make_zero',
      '-y', output,
    ]);
    return ok ? output : null;
  }

  /// 附：只要快速裁（不压缩、关键帧对齐），秒出
  static Future<String?> trimFast({
    required String inputPath,
    required double startSec,
    required double durationSec,
  }) async {
    await init();
    final output = _out('fasttrim_${DateTime.now().millisecondsSinceEpoch}.mp4');
    final ok = await _run([
      '-ss', '${startSec.toStringAsFixed(3)}',
      '-i', inputPath,
      '-t', '${durationSec.toStringAsFixed(3)}',
      '-c', 'copy',
      '-avoid_negative_ts', 'make_zero',
      '-y', output,
    ]);
    return ok ? output : null;
  }
}