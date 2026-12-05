import 'dart:async';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new_full/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_full/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_full/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_full/session.dart';
import 'package:ffmpeg_kit_flutter_new_full/ffmpeg_session.dart';
import 'package:path_provider/path_provider.dart';

class AudioFFmpegResult {
  final bool ok;
  final String outputPath;
  final int? returnCode;
  final String? log;
  AudioFFmpegResult({
    required this.ok,
    required this.outputPath,
    this.returnCode,
    this.log,
  });
}

class AudioFFmpegService {
  static FFmpegSession? _current;

  static String q(String p) => '"${p.replaceAll('"', r'\"')}"';

  static Future<Directory> get outDir async {
    final base = await getTemporaryDirectory();
    final d = Directory('${base.path}/audio_out');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// 探测音频总时长（秒）
  static Future<double> probeDurationSec(String path) async {
    try {
      final s = await FFprobeKit.getMediaInformation(path);
      final info = s.getMediaInformation();
      final dur = info?.getDuration();
      if (dur == null) return 0;
      return double.tryParse(dur) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 执行裁剪+转码
  static Future<AudioFFmpegResult> trimAndConvert({
    required String input,
    required String output,
    required double startSec,
    required double endSec,
    required String targetExt, // mp3/wav/m4a/aac/flac/ogg
    required int bitrateKbps,
    required int sampleRate,
    void Function(double p)? onProgress,
    void Function(String line)? onLog,
  }) async {
    final comp = Completer<AudioFFmpegResult>();
    final dur = (endSec - startSec).clamp(0.0, 1e9).toDouble();

    final codecArgs = _codecArgs(targetExt, bitrateKbps);

    final cmd = [
      '-y',
      '-ss', startSec.toStringAsFixed(3),
      '-i', q(input),
      '-t', dur.toStringAsFixed(3),
      '-vn',
      ...codecArgs,
      '-ar', '$sampleRate',
      '-map_metadata', '0',
      q(output),
    ].join(' ');

    final session = await FFmpegKit.executeAsync(
      cmd,
          (s) async {
        final rc = await s.getReturnCode();
        final ok = ReturnCode.isSuccess(rc);
        String? log;
        if (!ok) log = await s.getAllLogsAsString();
        if (!comp.isCompleted) {
          comp.complete(AudioFFmpegResult(
            ok: ok,
            outputPath: output,
            returnCode: rc?.getValue(),
            log: log,
          ));
        }
        _current = null;
      },
          (log) => onLog?.call(log.getMessage() ?? ''),
          (st) {
        if (dur > 0 && onProgress != null) {
          final t = st.getTime() / 1000.0;
          onProgress((t / dur).clamp(0.0, 1.0));
        }
      },
    );
    _current = session;
    return comp.future;
  }

  static List<String> _codecArgs(String ext, int br) {
    switch (ext.toLowerCase()) {
      case 'mp3':
        return ['-c:a', 'libmp3lame', '-b:a', '${br}k'];
      case 'wav':
        return ['-c:a', 'pcm_s16le'];
      case 'm4a':
      case 'aac':
        return ['-c:a', 'aac', '-b:a', '${br}k'];
      case 'flac':
        return ['-c:a', 'flac'];
      case 'ogg':
        return ['-c:a', 'libvorbis', '-b:a', '${br}k'];
      default:
        return ['-c:a', 'aac', '-b:a', '${br}k'];
    }
  }

  static Future<void> cancel() async {
    final s = _current;
    if (s != null) {
      await FFmpegKit.cancel(s.getSessionId());
      _current = null;
    }
  }
}