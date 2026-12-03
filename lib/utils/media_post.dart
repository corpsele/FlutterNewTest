import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

class VideoPost {
  static const _method = MethodChannel('media_post');
  static const _event = EventChannel('meida_post/progress');

  static Stream<Map<String, dynamic>> get progress =>
      _event.receiveBroadcastStream().map((e) => Map<String, dynamic>.from(e as Map));

  static Future<bool> cancel() async =>
      (await _method.invokeMethod<bool>('cancel')) ?? false;

  static Future<Map<String, dynamic>> compress({
    required String inputPath,
    String? outputPath,
    int maxHeight = 720,
    int crf = 26,               // 23=高画质 28=小体积，仅用于映射码率
    double? startSec,
    double? durationSec,
    bool audioOnly = false,
    bool mute = false,
  }) async {
    final out = outputPath ??
        '${inputPath.replaceAll(RegExp(r'\.[^.]+$'), '')}_hw_${DateTime.now().millisecondsSinceEpoch}.mp4';

    final result = await _method.invokeMethod<Map>('compress', {
      'inputPath': inputPath,
      'outputPath': out,
      'maxHeight': maxHeight,
      'crf': crf,
      'startSec': startSec,
      'durationSec': durationSec,
      'audioOnly': audioOnly,
      'mute': mute,
    });
    return Map<String, dynamic>.from(result!);
  }

  /// 校验输出是否存在
  static Future<bool> exists(String path) => File(path).exists();

  static String fileName(String path) => p.basename(path);
}