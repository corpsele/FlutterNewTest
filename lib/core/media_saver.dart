import 'dart:io';
import 'package:flutter/services.dart';

class MediaSaver {
  static const _ch = MethodChannel('media_saver');

  /// 保存到系统相册（Android MediaStore / iOS PhotoKit）
  static Future<String?> save({
    required String path,
    required String kind, // 'video' | 'audio' | 'image'
  }) async {
    if (!File(path).existsSync()) return null;
    try {
      return await _ch.invokeMethod<String>('save', {
        'path': path,
        'kind': kind,
      });
    } on PlatformException catch (e) {
      throw Exception('保存失败: ${e.message}');
    }
  }

  /// 保存到公共 Download 目录（新增）
  static Future<String?> saveToDownloads({
    required String path,
    required String fileName,
    String mime = 'video/mp4',
  }) async {
    if (!File(path).existsSync()) return null;
    try {
      return await _ch.invokeMethod<String>('saveToDownloads', {
        'path': path,
        'name': fileName,
        'mime': mime,
      });
    } on PlatformException catch (e) {
      throw Exception('保存到 Download 失败: ${e.message}');
    }
  }
}