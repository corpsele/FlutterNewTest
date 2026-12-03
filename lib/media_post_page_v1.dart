import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'package:flutternewtest/utils/media_post.dart';

class MediaPostPageV1 extends StatefulWidget {
  const MediaPostPageV1({super.key});
  @override
  State<MediaPostPageV1> createState() => _MediaPostPageStateV1();
}

class _MediaPostPageStateV1 extends State<MediaPostPageV1> {
  final _picker = ImagePicker();
  String? _input;
  String? _inputName;

  bool _busy = false;
  double _progress = 0;
  String? _result;
  String? _error;

  StreamSubscription<Map<String, dynamic>>? _sub;

  @override
  void initState() {
    super.initState();
    print("=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-= media_post_page_v1 initState");
    _sub = VideoPost.progress.listen((e) {
      if (!mounted) return;
      setState(() => _progress = (e['progress'] as num?)?.toDouble() ?? 0);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _pick() async {
    final f = await _picker.pickVideo(source: ImageSource.gallery);
    if (f == null) return;
    // iOS 相册拿到的是临时副本，原生可读
    setState(() {
      _input = f.path;
      _inputName = f.name;
      _result = null;
      _error = null;
      _progress = 0;
    });
  }

  Future<void> _run({
    int maxHeight = 720,
    int crf = 26,
    double? startSec,
    double? durationSec,
    bool audioOnly = false,
    bool mute = false,
  }) async {
    if (_input == null) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _result = null;
      _error = null;
    });
    try {
      final dir = await getTemporaryDirectory();
      final ext = audioOnly ? 'm4a' : 'mp4';
      final out =
          '${dir.path}/hw_${audioOnly ? "audio" : mute ? "mute" : "compress"}_${DateTime.now().millisecondsSinceEpoch}.$ext';

      final r = await VideoPost.compress(
        inputPath: _input!,
        outputPath: out,
        maxHeight: maxHeight,
        crf: crf,
        startSec: startSec,
        durationSec: durationSec,
        audioOnly: audioOnly,
        mute: mute,
      );
      final exists = await VideoPost.exists(out);
      print("=-=-=-=-=-=-=-=-=-=-=-=-=-= media_post_page_v1 _run out exists = $exists");
      setState(() {
        _result =
        '${VideoPost.fileName(out)}\n'
            '${r['width']}x${r['height']} · '
            '${r['durationMs']}ms · '
            '${((r['sizeBytes'] as num) / 1024 / 1024).toStringAsFixed(2)}MB\n'
            '文件存在: $exists';
      });
    } catch (e) {
      print("=-=-=-=-=-=-=-=-=-=-=-=-=-= media_post_page_v1 _run error = $e");
      setState(() => _error = e.toString());
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _trimDialog() async {
    final s = TextEditingController(text: '0');
    final d = TextEditingController(text: '10');
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('截取并压缩'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: s, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '起始秒')),
          TextField(controller: d, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '时长秒')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('开始')),
        ],
      ),
    );
    if (ok == true) {
      await _run(startSec: double.tryParse(s.text), durationSec: double.tryParse(d.text));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('硬件加速视频处理'),
        actions: [
          if (_busy)
            IconButton(
              icon: const Icon(Icons.stop),
              tooltip: '取消',
              onPressed: () => VideoPost.cancel(),
            ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.video_library),
              label: Text(_inputName ?? '选择视频'),
            ),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(onPressed: _busy ? null : () => _run(), child: const Text('压缩 720p')),
              OutlinedButton(onPressed: _busy ? null : () => _run(maxHeight: 1080, crf: 23),
                  child: const Text('压缩 1080p')),
              OutlinedButton(onPressed: _busy ? null : _trimDialog, child: const Text('截取+压缩')),
              OutlinedButton(onPressed: _busy ? null : () => _run(audioOnly: true),
                  child: const Text('抽音频')),
              OutlinedButton(onPressed: _busy ? null : () => _run(mute: true),
                  child: const Text('去音轨')),
            ]),
            const SizedBox(height: 24),
            if (_busy) ...[
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 8),
              Text('处理中 ${(_progress * 100).toStringAsFixed(0)}%', textAlign: TextAlign.center),
            ],
            if (_result != null) ...[
              const Divider(),
              SelectableText(_result!, style: const TextStyle(fontSize: 13)),
            ],
            if (_error != null) ...[
              const Divider(),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
          ],
        ),
      ),
    );
  }
}