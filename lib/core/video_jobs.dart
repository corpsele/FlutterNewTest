import 'dart:io';
import 'ffmpeg_service.dart';

String _q(String p) => '"${p.replaceAll('"', '\\"')}"';

enum EncoderPref { auto, hardware, software , softwareMpeg4 }

class SplitOptions {
  /// 模式：seconds=每N秒 / parts=均分N段 / points=按时间点(秒)
  final int mode; // 0 seconds, 1 parts, 2 points
  final int segmentSec;
  final int parts;
  final List<double> points;
  final bool alignKeyframe;

  const SplitOptions({
    this.mode = 0,
    this.segmentSec = 10,
    this.parts = 4,
    this.points = const [],
    this.alignKeyframe = true,
  });
}

class VideoJobs {
  // static String _q(String p) => FFmpegService._q(p);

  /// 按平台选硬编：Android=MediaCodec(h264_mediacodec), iOS=VideoToolbox(h264_videotoolbox)
  static String _videoCodec(EncoderPref pref) {
    if (pref == EncoderPref.software) return 'libx264';
    if (pref == EncoderPref.hardware) {
      return Platform.isIOS ? 'h264_videotoolbox' : 'h264_mediacodec';
    }
    return Platform.isIOS ? 'h264_videotoolbox' : 'libx264';
    // auto: iOS 硬编稳；Android 硬编机型差异大，默认软编兜底
  }

  // static List<String> _encArgs(EncoderPref pref, int crf) {
  //   if (pref == EncoderPref.software) {
  //     if (Platform.isIOS) {
  //       return ['-c:v', 'libx264', '-crf', '$crf', '-preset', 'veryfast'];
  //     }
  //     // Android full 包没有 libx264，用内置 mpeg4 兜底
  //     return ['-c:v', 'mpeg4', '-q:v', '4'];
  //   }
  //   final codec = Platform.isIOS ? 'h264_videotoolbox' : 'h264_mediacodec';
  //   return ['-c:v', codec, '-b:v', '2M'];
  // }

  static List<String> _encArgs(EncoderPref pref, int crf) {
    switch (pref) {
      case EncoderPref.software:
        return ['-c:v', 'libx264', '-crf', '$crf', '-preset', 'veryfast'];
      case EncoderPref.softwareMpeg4:
        return ['-c:v', 'mpeg4', '-q:v', '${(crf / 6).round().clamp(2, 6)}'];
      case EncoderPref.hardware:
      case EncoderPref.auto:
        final codec = Platform.isIOS ? 'h264_videotoolbox' : 'h264_mediacodec';
        return ['-c:v', codec, '-b:v', '2M'];
    }
  }

  // static List<String> _encArgs(EncoderPref pref, int crf) {
  //   final c = _videoCodec(pref);
  //   final args = <String>['-c:v', c];
  //   if (c == 'libx264') {
  //     args.addAll(['-preset', 'veryfast', '-crf', '$crf', '-pix_fmt', 'yuv420p']);
  //   } else if (c == 'h264_videotoolbox') {
  //     // VideoToolbox 用 -b:v 或 -q，crf 映射到码率
  //     final bitrate = (2500000 * (30 / (crf.clamp(18, 36) - 18 + 6))).toInt();
  //     args.addAll(['-b:v', '${bitrate}', '-pix_fmt', 'nv12']);
  //   } else {
  //     // mediacodec
  //     args.addAll(['-b:v', '${4000000}', '-pix_fmt', 'yuv420p']);
  //   }
  //   return args;
  // }

  /// 压缩成 MP4
  static Future<FFmpegResult> compressToMp4({
    required String input,
    required String output,
    required int totalMs,
    required void Function(double, dynamic) onProgress,
    int crf = 28,
    EncoderPref encoder = EncoderPref.auto,
    Future<void> Function(String log)? onLog,
  }) {
    final args = _encArgs(encoder, crf);
    final cmd = [
      '-y', '-i', _q(input),
      ...args,
      '-movflags', '+faststart',
      '-c:a', 'aac', '-b:a', '128k',
      _q(output),
    ].join(' ');
    return FFmpegService.run(command: cmd, totalMs: totalMs, onProgress: onProgress, onLog: onLog);
  }

  /// 按固定秒数切片：segment 复用一次解码，进度按总时长算
  static Future<FFmpegResult> splitBySeconds({
    required String input,
    required String outDir,
    required String baseName,
    required int totalMs,
    required int segmentSec,
    required void Function(double, dynamic) onProgress,
  }) {
    final pattern = '$outDir/${baseName}_%03d.mp4';
    final cmd = '-y -i ${_q(input)} '
        '-c copy -map 0 -f segment -segment_time $segmentSec '
        '-reset_timestamps 1 ${_q(pattern)}';
    return FFmpegService.run(
        command: cmd, totalMs: totalMs, onProgress: onProgress);
  }

  static Future<FFmpegResult> extractAudio({
    required String input,
    required String output,
    required int totalMs,
    required void Function(double, dynamic) onProgress,
  }) {
    final cmd = ['-y', '-i', _q(input), '-vn', '-c:a', 'aac', '-b:a', '192k', _q(output)].join(' ');
    return FFmpegService.run(command: cmd, totalMs: totalMs, onProgress: onProgress);
  }

  static Future<FFmpegResult> extractVideoNoAudio({
    required String input,
    required String output,
    required int totalMs,
    required void Function(double, dynamic) onProgress,
  }) {
    final cmd = ['-y', '-i', _q(input), '-an', '-c:v', 'copy', _q(output)].join(' ');
    return FFmpegService.run(command: cmd, totalMs: totalMs, onProgress: onProgress);
  }

  /// 通用切片入口
  static Future<FFmpegResult> split({
    required String input,
    required String outDir,
    required String baseName,
    required int totalMs,
    required SplitOptions opt,
    required void Function(double, dynamic) onProgress,
  }) {
    final pattern = '$outDir/${baseName}_%03d.mp4';
    final vf = opt.alignKeyframe && opt.mode == 0
        ? '-force_key_frames "expr:gte(t,n_forced*${opt.segmentSec})"'
        : '';

    String segArgs;
    switch (opt.mode) {
      case 1: // 均分 N 段
        final each = totalMs / 1000 / opt.parts;
        segArgs = '-f segment -segment_times ${_evenTimes(each, opt.parts)}';
        break;
      case 2: // 自定义时间点
        segArgs = '-f segment -segment_times ${opt.points.join(',')}';
        break;
      default: // 每 N 秒
        segArgs = '-f segment -segment_time ${opt.segmentSec}';
    }

    final cmd = [
      '-y', '-i', _q(input),
      if (vf.isNotEmpty) vf,
      '-c', 'copy', '-map', '0',
      segArgs, '-reset_timestamps', '1',
      _q(pattern),
    ].join(' ');

    return FFmpegService.run(command: cmd, totalMs: totalMs, onProgress: onProgress);
  }

  static String _evenTimes(double each, int parts) {
    return List.generate(parts - 1, (i) => ((i + 1) * each).toStringAsFixed(2)).join(',');
  }

  static Future<FFmpegResult> cutRange({
    required String input,
    required String output,
    required int totalMs,
    required double startSec,
    required double endSec,
    required void Function(double, dynamic) onProgress,
  }) {
    final dur = endSec - startSec;
    final cmd = [
      '-y', '-ss', startSec.toStringAsFixed(3), '-i', _q(input),
      '-t', dur.toStringAsFixed(3),
      '-c', 'copy', '-avoid_negative_ts', 'make_zero',
      _q(output),
    ].join(' ');
    return FFmpegService.run(
        command: cmd, totalMs: (dur * 1000).toInt(), onProgress: onProgress);
  }

  /// 按起止时间裁剪（流复制，快，切点可能对不齐关键帧）
  static Future<FFmpegResult> cutCopy({
    required String input,
    required String output,
    required int totalMs,
    required double startSec,
    required double endSec,
    required void Function(double, dynamic) onProgress,
    Future<void> Function(String log)? onLog,
  }) {
    final dur = (endSec - startSec).clamp(0.0, 1e9);
    final cmd = [
      '-y',
      '-ss', startSec.toStringAsFixed(3),
      '-i', _q(input),
      '-t', dur.toStringAsFixed(3),
      '-c', 'copy',
      '-avoid_negative_ts', 'make_zero',
      _q(output),
    ].join(' ');
    return FFmpegService.run(
      command: cmd,
      totalMs: (dur * 1000).toInt(),
      onProgress: onProgress,
      onLog: onLog,
    );
  }

  /// 按起止时间裁剪并压缩成 mp4（重编码，切点精确）
  static Future<FFmpegResult> cutAndCompress({
    required String input,
    required String output,
    required int totalMs,
    required double startSec,
    required double endSec,
    required void Function(double, dynamic) onProgress,
    int crf = 28,
    EncoderPref encoder = EncoderPref.auto,
    Future<void> Function(String log)? onLog,
  }) {
    final dur = (endSec - startSec).clamp(0.0, 1e9);
    final args = _encArgs(encoder, crf);
    final cmd = [
      '-y',
      '-ss', startSec.toStringAsFixed(3),
      '-i', _q(input),
      '-t', dur.toStringAsFixed(3),
      ...args,
      '-movflags', '+faststart',
      '-c:a', 'aac',
      '-b:a', '128k',
      _q(output),
    ].join(' ');
    return FFmpegService.run(
      command: cmd,
      totalMs: (dur * 1000).toInt(),
      onProgress: onProgress,
      onLog: onLog,
    );
  }


  /// 高级压缩：分辨率 + 码率 + 帧率 + 旋转 + 镜像 + CRF
  static Future<FFmpegResult> compressAdvanced({
    required String input,
    required String output,
    required int totalMs,
    required void Function(double, dynamic) onProgress,
    Future<void> Function(String log)? onLog,

    int? width,              // 目标宽（0/null=不改）
    int? height,             // 目标高
    int? bitrateKbps,        // 视频码率 kbps（0=null=用 crf）
    int? fps,                // 帧率（0/null=不改）
    int rotateDeg = 0,       // 0/90/180/270/360
    bool hflip = false,      // 水平镜像
    bool vflip = false,      // 垂直镜像
    int crf = 28,
    int audioKbps = 128,
    EncoderPref encoder = EncoderPref.auto,
    bool targetMp4 = true,
  }) {
    final filters = <String>[];

    // 旋转：用 transpose 精确控制
    // 注意：-displaymatrix 自动旋转会叠加，这里显式用 transpose
    switch (rotateDeg) {
      case 90:
        filters.add('transpose=1');   // 90° 顺时针
        break;
      case 180:
        filters.add('transpose=1,transpose=1');
        break;
      case 270:
        filters.add('transpose=2');   // 90° 逆时针 = 270° 顺时针
        break;
      case 360:
      case 0:
        break;
    }

    if (hflip) filters.add('hflip');
    if (vflip) filters.add('vflip');

    // 缩放（放在旋转之后，保证 width/height 对应最终画面）
    if (width != null && width > 0 && height != null && height > 0) {
      // force_original_aspect_ratio=decrease 防止变形
      filters.add(
        'scale=$width:$height:force_original_aspect_ratio=decrease,'
            'pad=$width:$height:(ow-iw)/2:(oh-ih)/2',
      );
    } else if (width != null && width > 0) {
      filters.add('scale=$width:-2');
    } else if (height != null && height > 0) {
      filters.add('scale=-2:$height');
    }

    final vf = filters.join(',');

    final args = <String>[
      '-y',
      '-i', _q(input),
      // 音视频都保留
      '-c:a', 'aac', '-b:a', '${audioKbps}k',
    ];

    // 视频编码器
    //

    // 选编码器
    String codec;
    switch (encoder) {
      case EncoderPref.software:
        codec = 'libx264';
        break;
      case EncoderPref.softwareMpeg4:
        codec = 'mpeg4';
        break;
      case EncoderPref.hardware:
      case EncoderPref.auto:
        codec = Platform.isIOS ? 'h264_videotoolbox' : 'h264_mediacodec';
        break;
    }
    args.addAll(['-c:v', codec]);

    if (codec == 'libx264') {
      args.addAll(['-preset', 'veryfast']);
      if (bitrateKbps != null && bitrateKbps > 0) {
        args.addAll([
          '-b:v', '${bitrateKbps}k',
          '-maxrate', '${(bitrateKbps * 1.5).round()}k',
          '-bufsize', '${bitrateKbps * 2}k',
        ]);
      } else {
        args.addAll(['-crf', '$crf']);
      }
      args.addAll(['-pix_fmt', 'yuv420p']);
    } else if (codec == 'mpeg4') {
      // 内置 MPEG-4 Part 2，无 GPL 依赖，任何平台都有
      final b = (bitrateKbps != null && bitrateKbps > 0) ? bitrateKbps : 3000;
      args.addAll([
        '-b:v', '${b}k',
        '-q:v', '${(crf / 6).round().clamp(2, 6)}',
        '-pix_fmt', 'yuv420p',
      ]);
    } else if (codec == 'h264_videotoolbox') {
      final b = (bitrateKbps != null && bitrateKbps > 0)
          ? bitrateKbps
          : (2000 + (36 - crf.clamp(18, 36)) * 150);
      args.addAll(['-b:v', '${b}k', '-pix_fmt', 'nv12']);
    } else {
      final b = (bitrateKbps != null && bitrateKbps > 0) ? bitrateKbps : 3000;
      args.addAll([
        '-b:v', '${b}k',
        '-pix_fmt', 'yuv420p',
        '-profile:v', 'main',
      ]);
    }

    if (fps != null && fps > 0) {
      args.addAll(['-r', '$fps']);
    }

    if (vf.isNotEmpty) {
      args.addAll(['-vf', vf]);
    }

    if (targetMp4) {
      args.addAll(['-movflags', '+faststart', '-f', 'mp4']);
    }

    args.add(_q(output));

    final cmd = args.join(' ');
    return FFmpegService.run(
      command: cmd,
      totalMs: totalMs,
      onProgress: onProgress,
      onLog: onLog,
    );
  }
}