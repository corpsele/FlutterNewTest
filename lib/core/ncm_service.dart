import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:ncmdump/ncmdump.dart';

class NcmResult {
  final String outputPath;
  final String format;
  final int size;
  final int coverSize;
  const NcmResult({
    required this.outputPath,
    required this.format,
    required this.size,
    required this.coverSize,
  });
}

/// 顶层 worker：必须顶层，不能闭包，方便 compute 序列化
Map<String, dynamic> _ncmDecode(Map<String, dynamic> args) {
  final Uint8List raw = args['raw'] as Uint8List;
  final String inputPath = args['inputPath'] as String;
  final String outputDir = args['outputDir'] as String;

  final ncm = NCM();
  ncm.setRaw(raw);
  ncm.parse(); // 同步重活，已在后台 isolate

  final Uint8List music = ncm.music;
  final String fmt = (ncm.meta.format ?? 'mp3').toLowerCase();
  if (music.isEmpty) {
    throw StateError('NCM 解析失败：music 为空');
  }

  final base = inputPath
      .split(Platform.pathSeparator)
      .last
      .replaceAll(RegExp(r'\.ncm$', caseSensitive: false), '');
  final outPath = '$outputDir${Platform.pathSeparator}$base.$fmt';
  File(outPath).writeAsBytesSync(music);

  return {
    'path': outPath,
    'format': fmt,
    'size': music.length,
    'coverSize': ncm.image?.length ?? 0,
  };
}

class NcmService {
  static Future<NcmResult> convert({
    required String inputPath,
    required String outputDir,
  }) async {
    final raw = await File(inputPath).readAsBytes();
    final r = await compute(_ncmDecode, {
      'raw': raw,
      'inputPath': inputPath,
      'outputDir': outputDir,
    });
    return NcmResult(
      outputPath: r['path'] as String,
      format: r['format'] as String,
      size: r['size'] as int,
      coverSize: r['coverSize'] as int,
    );
  }

  /// 批量串行，别 Future.wait，否则同时开 N 个 isolate 爆内存
  static Future<List<NcmResult>> convertAll({
    required List<String> inputPaths,
    required String outputDir,
    void Function(int done, int total, String path)? onProgress,
  }) async {
    final out = <NcmResult>[];
    for (var i = 0; i < inputPaths.length; i++) {
      try {
        final r = await convert(
          inputPath: inputPaths[i],
          outputDir: outputDir,
        );
        out.add(r);
      } catch (e) {
        debugPrint('NCM 失败 ${inputPaths[i]}: $e');
      }
      onProgress?.call(i + 1, inputPaths.length, inputPaths[i]);
    }
    return out;
  }
}