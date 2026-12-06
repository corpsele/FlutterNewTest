import 'dart:io';
import 'package:file_picker/file_picker.dart';

class PickedFile {
  final String path;
  final String name;
  final int size;      // bytes
  final String? ext;   // 不含点，小写；可能为 null

  const PickedFile({
    required this.path,
    required this.name,
    required this.size,
    required this.ext,
  });

  String get sizeText {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class PickService {
  /// 选任意格式，支持多选
  /// [allowMultiple] 是否多选
  /// [extensions] 可选白名单，如 ['mp3','wav','mp4']；null/空 = 不限
  static Future<List<PickedFile>> pickAny({
    bool allowMultiple = true,
    List<String>? extensions,
    String? dialogTitle,
  }) async {
    final List<PlatformFile>? result =
    await FilePicker.pickFiles(
      type: extensions == null || extensions.isEmpty
          ? FileType.any
          : FileType.custom,
      allowedExtensions: extensions,
      dialogTitle: dialogTitle,
    );

    if (result == null || result.isEmpty) return const [];

    return result
        .where((f) => f.path != null)
        .map((f) => PickedFile(
      path: f.path!,
      name: f.name,
      size: f.lengthSync() ?? 0,
      ext: f.extension?.toLowerCase(),
    ))
        .toList();
  }

  /// 只选目录
  static Future<String?> pickDirectory() async {
    return FilePicker.getDirectoryPath();
  }

  /// 简化：按分类选
  static Future<List<PickedFile>> pickAudio({bool multi = true}) =>
      pickAny(allowMultiple: multi, extensions: const [
        'mp3', 'wav', 'm4a', 'aac', 'flac', 'ogg', 'amr', 'opus'
      ]);

  static Future<List<PickedFile>> pickVideo({bool multi = true}) =>
      pickAny(allowMultiple: multi, extensions: const [
        'mp4', 'mkv', 'mov', 'avi', 'flv', 'wmv', 'webm', '3gp'
      ]);

  static Future<List<PickedFile>> pickImage({bool multi = true}) =>
      pickAny(allowMultiple: multi, extensions: const [
        'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic'
      ]);

  static Future<List<PickedFile>> pickDocuments({bool multi = true}) =>
      pickAny(allowMultiple: multi, extensions: const [
        'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'csv'
      ]);
}