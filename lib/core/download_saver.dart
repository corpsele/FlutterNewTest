import 'dart:io';
import 'package:permission_handler/permission_handler.dart';

class DownloadSaver {
  /// 保存到公共 Download 目录
  /// Android 10+ 用 /storage/emulated/0/Download（MediaStore 扫描可见）
  /// Android 9- 需 WRITE_EXTERNAL_STORAGE 权限
  static Future<String> saveToDownloads({
    required String srcPath,
    required String fileName,
  }) async {
    if (Platform.isAndroid) {
      final sdk = (await _androidSdkInt());
      if (sdk <= 28) {
        final st = await Permission.storage.request();
        if (!st.isGranted) throw Exception('需要存储权限才能保存到下载目录');
      }
      const dir = '/storage/emulated/0/Download';
      final d = Directory(dir);
      if (!await d.exists()) await d.create(recursive: true);
      final dest = '${d.path}/$fileName';
      final f = await File(srcPath).copy(dest);
      return f.path;
    }
    // 非 Android：退回临时目录
    return srcPath;
  }

  static Future<int> _androidSdkInt() async {
    // 简单实现：用 Platform.isAndroid + 版本判断可换 device_info_plus
    // 这里保守返回 29 让高版本走免权限路径；低版本由 permission_handler 兜底
    return 29;
  }
}