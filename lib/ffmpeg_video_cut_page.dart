import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../core/ffmpeg_service.dart';
import '../core/video_jobs.dart';
import 'core/media_saver.dart';

class FFmpegVideoCutPage extends StatefulWidget {
  final File input;
  final int totalMs;
  final EncoderPref encoder;

  const FFmpegVideoCutPage({
    super.key,
    required this.input,
    required this.totalMs,
    required this.encoder,
  });

  @override
  State<FFmpegVideoCutPage> createState() => _FFmpegVideoCutPageState();
}

class _FFmpegVideoCutPageState extends State<FFmpegVideoCutPage> {
  VideoPlayerController? _ctrl;
  bool _ready = false;

  double _start = 0; // 秒
  double _end = 0; // 秒
  bool _busy = false;
  double _progress = 0;
  final List<String> _logs = [];
  String? _outPath;

  double get _totalSec => widget.totalMs / 1000.0;

  @override
  void initState() {
    super.initState();
    _end = _totalSec;
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    final c = VideoPlayerController.file(widget.input);
    try {
      await c.initialize();
      await c.setLooping(false);
      if (!mounted) return;
      setState(() {
        _ctrl = c;
        _ready = true;
      });
      c.addListener(_onTick);
    } catch (e) {
      _log('❌ 预览初始化失败: $e');
    }
  }

  void _onTick() {
    if (!mounted || _ctrl == null) return;
    final pos = _ctrl!.value.position.inMilliseconds / 1000.0;
    // 播放到终点自动停
    if (_ctrl!.value.isPlaying && pos >= _end) {
      _ctrl!.pause();
      _ctrl!.seekTo(Duration(milliseconds: (_start * 1000).toInt()));
    }
  }

  void _log(String s) {
    if (!mounted) return;
    final ts = DateTime.now().toIso8601String().substring(11, 19);
    setState(() => _logs.insert(0, '[$ts] $s'));
  }

  Future<void> _previewRange() async {
    if (_ctrl == null) return;
    await _ctrl!.seekTo(Duration(milliseconds: (_start * 1000).toInt()));
    await _ctrl!.play();
  }

  Future<void> _saveToDownloads() async {
    if (_outPath == null) return;
    final name = _outPath!.split(Platform.pathSeparator).last;
    try {
      final id = await MediaSaver.saveToDownloads(
        path: _outPath!,
        fileName: name,
        mime: 'video/mp4',
      );
      _log('📥 已存入 Download: $id');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已保存到「下载」目录')),
      );
    } catch (e) {
      _log('❌ 保存下载失败: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存失败: $e')),
      );
    }
  }

  Future<void> _saveToGallery() async {
    if (_outPath == null) return;
    final name = _outPath!.split(Platform.pathSeparator).last;
    try {
      final id = await MediaSaver.save(path: _outPath!, kind: 'video');
      _log('📥 已存入相册: $id');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已保存到相册')),
      );
    } catch (e) {
      _log('❌ 保存相册失败: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存失败: $e')),
      );
    }
  }

  Future<void> _doCut() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _outPath = null;
    });
    _log('▶ 裁剪 ${_start.toStringAsFixed(2)}s ~ ${_end.toStringAsFixed(2)}s');

    final od = await FFmpegService.outDir;
    final base = widget.input.path
        .split(Platform.pathSeparator)
        .last
        .replaceAll(RegExp(r'\.[^.]+$'), '');
    final o = '${od.path}/${base}_cut_${DateTime.now().millisecondsSinceEpoch}.mp4';

    final r = await VideoJobs.cutAndCompress(
      input: widget.input.path,
      output: o,
      totalMs: widget.totalMs,
      startSec: _start,
      endSec: _end,
      encoder: widget.encoder,
      onProgress: (p, st) {
        if (mounted) setState(() => _progress = p);
      },
      onLog: (s) async => _log(s),
    );

    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.ok) {
        _progress = 1;
        _outPath = o;
      }
    });
    if (r.ok) {
      _log('✅ 完成: $o');
    } else {
      _log('❌ 失败: ${r.message}');
    }
  }

  String _fmt(double s) {
    final m = (s ~/ 60).toString().padLeft(2, '0');
    final ss = (s % 60).toStringAsFixed(2).padLeft(5, '0');
    return '$m:$ss';
  }

  @override
  void dispose() {
    _ctrl?.removeListener(_onTick);
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasRange = _end > _start;

    return Scaffold(
      appBar: AppBar(title: const Text('按时间裁剪')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ===== 预览区 =====
              AspectRatio(
                aspectRatio: _ready && _ctrl!.value.isInitialized
                    ? _ctrl!.value.aspectRatio
                    : 16 / 9,
                child: Container(
                  color: Colors.black,
                  child: _ready && _ctrl!.value.isInitialized
                      ? VideoPlayer(_ctrl!)
                      : const Center(
                    child: CircularProgressIndicator(),
                  ),
                ),
              ),
              const SizedBox(height: 8),

              // ===== 播放控制 =====
              Row(
                children: [
                  IconButton(
                    icon: Icon(_ctrl?.value.isPlaying == true
                        ? Icons.pause
                        : Icons.play_arrow),
                    onPressed: () {
                      if (_ctrl == null) return;
                      if (_ctrl!.value.isPlaying) {
                        _ctrl!.pause();
                      } else {
                        _previewRange();
                      }
                    },
                  ),
                  TextButton(
                    onPressed: _busy ? null : _previewRange,
                    child: const Text('播放'),
                  ),
                  const Spacer(),
                  Text(
                    '${_fmt(_start)} → ${_fmt(_end)}  (${(_end - _start).toStringAsFixed(2)}s)',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),

              const SizedBox(height: 8),

              // ===== 双滑块 =====
              if (_totalSec > 0)
                RangeSlider(
                  min: 0,
                  max: _totalSec,
                  values: RangeValues(
                    _start.clamp(0, _totalSec),
                    _end.clamp(0, _totalSec),
                  ),
                  labels: RangeLabels(_fmt(_start), _fmt(_end)),
                  divisions: (_totalSec * 10).round().clamp(1, 100000),
                  onChanged: _busy
                      ? null
                      : (v) {
                    setState(() {
                      _start = v.start;
                      _end = v.end;
                    });
                    if (_ctrl != null && !_ctrl!.value.isPlaying) {
                      _ctrl!.seekTo(Duration(
                          milliseconds: (v.start * 1000).toInt()));
                    }
                  },
                ),

              // ===== 精确输入 =====
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: '起始(秒)',
                        isDense: true,
                      ),
                      keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                      controller: TextEditingController(
                          text: _start.toStringAsFixed(2)),
                      onSubmitted: (s) {
                        final v = double.tryParse(s);
                        if (v != null && v >= 0 && v < _end) {
                          setState(() => _start = v);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: '结束(秒)',
                        isDense: true,
                      ),
                      keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                      controller:
                      TextEditingController(text: _end.toStringAsFixed(2)),
                      onSubmitted: (s) {
                        final v = double.tryParse(s);
                        if (v != null && v > _start && v <= _totalSec) {
                          setState(() => _end = v);
                        }
                      },
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 8),

              // ===== 进度 =====
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: _progress, minHeight: 8),
              ),
              Text('${(_progress * 100).toStringAsFixed(1)}%',
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 12)),

              const SizedBox(height: 8),

              // ===== 执行按钮 =====
              FilledButton.icon(
                onPressed: (_busy || !hasRange) ? null : _doCut,
                icon: const Icon(Icons.content_cut),
                label: Text(_busy
                    ? '处理中…'
                    : '裁剪并压缩 (${(_end - _start).toStringAsFixed(2)}s)'),
              ),

              if (_outPath != null)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    border: Border.all(color: Colors.green.shade200),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '输出: ${_outPath!.split(Platform.pathSeparator).last}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _outPath!,
                        style: TextStyle(fontSize: 10, color: Colors.grey.shade700),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _busy ? null : _saveToDownloads,
                              icon: const Icon(Icons.download, size: 18),
                              label: const Text('保存到下载'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : _saveToGallery,
                              icon: const Icon(Icons.photo_library, size: 18),
                              label: const Text('保存到相册'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

              const SizedBox(height: 8),

              // ===== 日志 =====
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  padding: const EdgeInsets.all(8),
                  child: ListView.builder(
                    itemCount: _logs.length,
                    itemBuilder: (_, i) => Text(
                      _logs[i],
                      style: const TextStyle(
                        color: Colors.greenAccent,
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}