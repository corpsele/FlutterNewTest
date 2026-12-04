import 'dart:async';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new_full/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_full/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_full/media_information.dart';
import 'package:ffmpeg_kit_flutter_new_full/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_full/session.dart';
import 'package:ffmpeg_kit_flutter_new_full/statistics.dart';
import 'package:ffmpeg_kit_flutter_new_full/log.dart';
import 'package:path_provider/path_provider.dart';

class FFmpegResult {
  final bool ok;
  final List<String> outputs;
  final String message;
  FFmpegResult(this.ok, this.outputs, this.message);
}

class FFmpegService {
  static Future<Directory> get outDir async {
    final d = await getTemporaryDirectory();
    final o = Directory('${d.path}/video_toolkit_out');
    if (!o.existsSync()) o.createSync(recursive: true);
    return o;
  }

  /// 用 ffprobe 拿总时长（毫秒），进度分母
  static Future<int> probeDurationMs(String path) async {
    final session = await FFprobeKit.getMediaInformation(path);
    final info = session.getMediaInformation();
    final dur = info?.getDuration();
    if (dur == null) return 0;
    return (double.tryParse(dur)! * 1000).toInt();
  }

  static String _q(String p) => '"${p.replaceAll('"', '\\"')}"';

  /// 统一执行入口：带统计进度、可取消
  static Future<FFmpegResult> run({
    required String command,
    required int totalMs,
    required void Function(double progress, Statistics st) onProgress,
    Future<void> Function(String log)? onLog,
  }) async {
    final outputs = <String>[];
    final completer = Completer<FFmpegResult>();

    final session = await FFmpegKit.executeAsync(
      command,
          (Session s) async {
        final code = await s.getReturnCode();
        final ok = ReturnCode.isSuccess(code);
        if (ok) {
          completer.complete(FFmpegResult(true, outputs, 'done'));
        } else {
          final err = await s.getFailStackTrace() ?? await s.getOutput() ?? 'unknown';
          print("=-=-=-=-=-=-=-=-=- ffmpeg_service run command = ${command}, err = ${err}");
          completer.complete(FFmpegResult(false, outputs, err));
        }
      },
          (Log log) {
        onLog?.call(log.getMessage() ?? '');
      },
          (Statistics st) {
        final t = st.getTime();
        if (totalMs > 0 && t > 0) {
          onProgress((t / totalMs).clamp(0.0, 1.0), st);
        }
      },
    );

    // 从命令里扒出输出路径（约定：输出参数在最后）
    final parts = command.split(' ');
    for (final p in parts.reversed) {
      if (p.startsWith('"') && p.endsWith('"')) {
        outputs.add(p.substring(1, p.length - 1));
        break;
      }
    }

    return completer.future;
  }

  static Future<void> cancel() async {
    await FFmpegKit.cancel();
  }


  /// 探测视频宽高、帧率、旋转角度
  static Future<Map<String, dynamic>> probeInfo(String path) async {
    final session = await FFprobeKit.getMediaInformation(path);
    final info = session.getMediaInformation();
    int w = 0, h = 0, rotation = 0;
    double fps = 0;

    final streams = info?.getStreams();
    if (streams != null) {
      for (final s in streams) {
        final type = s.getType();
        if (type == 'video') {
          w = int.tryParse('${s.getWidth()}') ?? 0;
          h = int.tryParse('${s.getHeight()}') ?? 0;
          fps = double.tryParse('${s.getAverageFrameRate()}') ?? 0;
          if (fps <= 0) fps = double.tryParse('${s.getAverageFrameRate()}') ?? 0;
          final side = s.getTags()?['rotate'];
          rotation = int.tryParse('$side') ?? 0;
          break;
        }
      }
    }
    return {'w': w, 'h': h, 'fps': fps, 'rotation': rotation};
  }
}