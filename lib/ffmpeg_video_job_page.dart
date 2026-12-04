import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'core/video_jobs.dart';
import 'core/ffmpeg_service.dart';
import 'package:ffmpeg_kit_flutter_new_full/ffmpeg_kit.dart';
import 'core/media_saver.dart';
import 'package:flutternewtest/ffmpeg_video_cut_page.dart';
import 'package:flutternewtest/ffmpeg_video_compress_page.dart';

class FfmpegVideoJobPage extends StatefulWidget {
  const FfmpegVideoJobPage({super.key});
  @override
  State<FfmpegVideoJobPage> createState() => _FfmpegVideoJobState();
}

class _FfmpegVideoJobState extends State<FfmpegVideoJobPage> {
  File? _src;
  String base = "";
  int _totalMs = 0;
  double _progress = 0;
  bool _busy = false;
  final List<String> _logs = [];
  final List<String> _results = [];

  EncoderPref _encoder = EncoderPref.auto;
  final _segSec = TextEditingController(text: '10');
  final _parts  = TextEditingController(text: '4');
  final _points = TextEditingController(text: '5,12,20');
  int _splitMode = 0;
  bool _alignKf = true; // ← 就是这行：是否对齐关键帧，默认开

  @override initState() {
    super.initState();


  }

  Future<void> _pick() async {
    await Permission.photos.request();
    await Permission.videos.request();
    final x = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (x == null) return;
    final f = File(x.path);
    final ms = await FFmpegService.probeDurationMs(f.path);
    setState(() {
      _src = f;
      _totalMs = ms;
      _progress = 0;
      _results.clear();
      _logs.clear();
    });
    _log('选中: ${f.path}  时长=${(ms / 1000).toStringAsFixed(1)}s');
  }

  void _log(String s) {
    setState(() => _logs.insert(0, '[${DateTime.now().toIso8601String().substring(11, 19)}] $s'));
  }

  Future<void> _run(Future<FFmpegResult> Function() job, String name) async {
    if (_src == null || _busy) return;
    setState(() {
      _busy = true;
      _progress = 0;
    });
    _log('▶ $name 开始');
    final r = await job();
    setState(() {
      _busy = false;
      _progress = r.ok ? 1 : _progress;
    });
    if (r.ok) {
      _results.addAll(r.outputs);
      _log('✅ $name 完成: ${r.outputs.join(', ')}');
    } else {
      _log('❌ $name 失败: ${r.message}');
      _log('命令可能有问题，看上面 ffmpeg 输出');
    }
  }

  Future<void> _openCompressPage() async {
    if (_src == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FFmpegVideoCompressPage(
          input: _src!,
          totalMs: _totalMs,
        ),
      ),
    );
  }

  Future<void> _openCutPage() async {
    if (_src == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FFmpegVideoCutPage(
          input: _src!,
          totalMs: _totalMs,
          encoder: _encoder,
        ),
      ),
    );
    // 从裁剪页返回后，如果那边保存了文件，这里不用处理；
    // 裁剪页内部有自己的日志和输出。
  }

  void _onProg(double p, dynamic st) {
    if (!mounted) return;
    setState(() => _progress = p);
  }

  void _openSplitSheet() {
    showModalBottomSheet(
      context: context, isScrollControlled: true,
      builder: (_) => Padding(
        padding: EdgeInsets.only(
            left: 20, right: 20, top: 20,
            bottom: MediaQuery.of(context).viewInsets.bottom + 20),
        child: StatefulBuilder(builder: (ctx, setS) {
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('分片方式', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            RadioListTile(value: 0, groupValue: _splitMode,
                title: const Text('每 N 秒'),
                onChanged: (v) => setS(() => _splitMode = v!)),
            RadioListTile(value: 1, groupValue: _splitMode,
                title: const Text('均分 N 段'),
                onChanged: (v) => setS(() => _splitMode = v!)),
            RadioListTile(value: 2, groupValue: _splitMode,
                title: const Text('按时间点(秒,逗号分隔)'),
                onChanged: (v) => setS(() => _splitMode = v!)),
            if (_splitMode == 0) TextField(controller: _segSec, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '每段秒数')),
            if (_splitMode == 1) TextField(controller: _parts, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '段数')),
            if (_splitMode == 2) TextField(controller: _points,
                decoration: const InputDecoration(labelText: '时间点，如 5,12,20')),
            const SizedBox(height: 8),
            SwitchListTile(value: _alignKf, onChanged: (v) => setS(() => _alignKf = v),
                title: const Text('对齐关键帧（精确切点，稍慢）')),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () async {
                Navigator.pop(ctx);
                final od = await FFmpegService.outDir;
                await _run(() => VideoJobs.split(
                  input: _src!.path, outDir: od.path, baseName: base,
                  totalMs: _totalMs, onProgress: _onProg,
                  opt: SplitOptions(
                    mode: _splitMode,
                    segmentSec: int.tryParse(_segSec.text) ?? 10,
                    parts: int.tryParse(_parts.text) ?? 4,
                    points: _points.text.split(',').map((e) => double.tryParse(e.trim()) ?? 0).where((e) => e > 0).toList(),
                    alignKeyframe: _alignKf,
                  ),
                ), '分片');
              },
              child: const Text('开始分片'),
            ),
          ]);
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dir = _src?.parent.path ?? '';
    base = _src != null
        ? RegExp(r'([^/]+)\.[^.]+$').firstMatch(_src!.path)?.group(1) ?? 'out'
        : 'out';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Video Toolkit'),
        actions: [
          if (_busy)
            IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => FFmpegService.cancel(),
            )
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_src == null
                        ? '未选择视频'
                        : '${_src!.path.split(Platform.pathSeparator).last}  '
                        '${(_totalMs / 1000).toStringAsFixed(1)}s'),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: _busy ? null : _pick,
                      icon: const Icon(Icons.video_library),
                      label: const Text('选择视频'),
                    ),
                  ],
                ),
              ),
            ),


            const SizedBox(height: 8),
            LinearProgressIndicator(value: _progress),
            const SizedBox(height: 4),
            Text('${(_progress * 100).toStringAsFixed(1)}%'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed: _busy || _src == null
                      ? null
                      : () async {
                    final o = '${(await FFmpegService.outDir).path}/${base}_compressed.mp4';
                    await _run(
                          () => VideoJobs.compressToMp4(
                        input: _src!.path,
                        output: o,
                        totalMs: _totalMs,
                        encoder: _encoder,
                        onProgress: _onProg,
                            // onLog: (s) async => _log(s),
                            onLog: (s) async {
                              print("ffmpeg_video_job_page run compressToMp4 onlog = ${s}");
                              _log(s);
                            }
                      ),
                      '压缩MP4',
                    );
                  },
                  child: const Text('压缩MP4'),
                ),
                ElevatedButton(
                  onPressed: _busy || _src == null
                      ? null
                      : () async {
                    await FFmpegKit.executeAsync(
                      '-encoders',
                          (s) async {
                        final out = await s.getOutput();
                        _log(out ?? '');
                      },
                          (log) {},
                          (st) {},
                    );
                    final o = '${(await FFmpegService.outDir).path}/${base}.m4a';
                    await _run(
                          () => VideoJobs.extractAudio(
                        input: _src!.path,
                        output: o,
                        totalMs: _totalMs,
                        onProgress: _onProg,
                      ),
                      '抽音频',
                    );
                  },
                  child: const Text('抽音频'),
                ),
                ElevatedButton(
                  onPressed: _busy || _src == null
                      ? null
                      : () async {
                    final o = '${(await FFmpegService.outDir).path}/${base}_noaudio.mp4';
                    await _run(
                          () => VideoJobs.extractVideoNoAudio(
                        input: _src!.path,
                        output: o,
                        totalMs: _totalMs,
                        onProgress: _onProg,
                      ),
                      '抽无声视频',
                    );
                  },
                  child: const Text('抽无声视频'),
                ),
                ElevatedButton(
                  onPressed: _busy || _src == null
                      ? null
                      : () async {
                    final od = await FFmpegService.outDir;
                    await _run(
                          () => VideoJobs.splitBySeconds(
                        input: _src!.path,
                        outDir: od.path,
                        baseName: base,
                        totalMs: _totalMs,
                        segmentSec: 10,
                        onProgress: _onProg,
                      ),
                      '每10秒切片',
                    );
                  },
                  child: const Text('每10秒切片'),
                ),
                ElevatedButton(
                  onPressed: _busy || _src == null
                      ? null
                      : () async {
                    final o = '${(await FFmpegService.outDir).path}/${base}_clip.mp4';
                    await _run(
                          () => VideoJobs.cutRange(
                        input: _src!.path,
                        output: o,
                        totalMs: _totalMs,
                        startSec: 2,
                        endSec: 8,
                        onProgress: _onProg,
                      ),
                      '裁剪2~8s',
                    );
                  },
                  child: const Text('裁剪2~8s'),
                ),
                ElevatedButton(
                  onPressed: _busy || _src == null
                      ? null
                      : () async {
                    _openCutPage();
                  },
                  child: const Text('裁剪界面'),
                ),
                ElevatedButton(
                  onPressed: _busy || _src == null ? null : _openCompressPage,
                  child: const Text('高级压缩…'),
                ),
              ],

            ),
            const SizedBox(height: 12),
            DropdownButton<EncoderPref>(
              value: _encoder,
              items: const [
                DropdownMenuItem(value: EncoderPref.auto, child: Text('自动')),
                DropdownMenuItem(value: EncoderPref.hardware, child: Text('硬编')),
                DropdownMenuItem(value: EncoderPref.software, child: Text('软编')),
              ],
              onChanged: _busy ? null : (v) => setState(() => _encoder = v!),
            ),
            const SizedBox(height: 10),
            if (_results.isNotEmpty)
              Container(
                constraints: const BoxConstraints(maxHeight: 160),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade300),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _results.length,
                  itemBuilder: (_, i) {
                    final e = _results[i];
                    final name = e.split(Platform.pathSeparator).last;
                    final isAudio = e.endsWith('.m4a');
                    return ListTile(
                      dense: true,
                      title: Text(name,
                          style: const TextStyle(fontSize: 12)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () async {
                              try {
                                final id = await MediaSaver.save(
                                  path: e,
                                  kind: isAudio ? 'audio' : 'video',
                                );
                                _log('📥 已存入相册: $id');
                              } catch (err) {
                                _log('❌ 存相册失败: $err');
                              }
                            },
                            child: const Text('存相册'),
                          ),
                          TextButton(
                            onPressed: () async {
                              try {
                                final id = await MediaSaver.saveToDownloads(
                                  path: e,
                                  fileName: name,
                                  mime: isAudio
                                      ? 'audio/m4a'
                                      : 'video/mp4',
                                );
                                _log('📥 已存入 Download: $id');
                              } catch (err) {
                                _log('❌ 存下载失败: $err');
                              }
                            },
                            child: const Text('存下载'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),

              SizedBox(
                height: 90,
                child: ListView(
                  children: _results
                      .map((e) => Text(e, style: const TextStyle(fontSize: 12)))
                      .toList(),
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.all(8),
                child: ListView(
                  children: _logs
                      .map((e) => Text(
                    e,
                    style: const TextStyle(
                        color: Colors.greenAccent,
                        fontFamily: 'monospace',
                        fontSize: 11),
                  ))
                      .toList(),
                ),
              ),
            )
          ],
        ),
      ),
    );
  }
}