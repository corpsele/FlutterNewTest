import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:audioplayers/audioplayers.dart';
import '../core/audio_ffmpeg_service.dart';
import '../core/download_saver.dart';

class FFmpegAudioCutPage extends StatefulWidget {
  const FFmpegAudioCutPage({super.key});
  @override
  State<FFmpegAudioCutPage> createState() => _FFmpegAudioCutPageState();
}

class _FFmpegAudioCutPageState extends State<FFmpegAudioCutPage> {
  String? _src;
  double _totalSec = 0;
  double _start = 0;
  double _end = 0;
  bool _busy = false;
  double _progress = 0;
  String _log = '';
  String? _outPath;

  final _player = AudioPlayer();
  StreamSubscription? _posSub;
  bool _previewing = false;
  double _previewEnd = 0;

  final _formats = ['mp3', 'wav', 'm4a', 'aac', 'flac', 'ogg'];
  String _fmt = 'mp3';
  int _bitrate = 192;
  final _rates = [16000, 22050, 44100, 48000];
  int _sr = 44100;

  @override
  void initState() {
    super.initState();
    _player.setReleaseMode(ReleaseMode.stop);
    _posSub = _player.onPositionChanged.listen((p) {
      // 试听到结束点自动停
      if (_previewing && p.inMilliseconds / 1000.0 >= _previewEnd) {
        _stopPreview();
      }
    });
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _player.stop();
    _player.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final dynamic r =
    await FilePicker.pickFiles(type: FileType.audio);
    if (r == null) return;

    PlatformFile? f;
    if (r is List<PlatformFile>) {
      if (r.isEmpty) return;
      f = r.first;
    } else {
      // FilePickerResult
      final files = (r as dynamic).files as List<PlatformFile>?;
      if (files == null || files.isEmpty) return;
      f = files.first;
    }

    final p = f.path;
    if (p == null) return;

    final dur = await AudioFFmpegService.probeDurationSec(p);
    setState(() {
      _src = p;
      _totalSec = dur;
      _start = 0;
      _end = dur;
      _outPath = null;
      _log = '已选: ${p.split(Platform.pathSeparator).last}  时长 ${dur.toStringAsFixed(1)}s';
    });
  }

  String _fmtSec(double s) {
    final m = (s ~/ 60).toString().padLeft(2, '0');
    final ss = (s % 60).floor().toString().padLeft(2, '0');
    final ms = ((s % 1) * 100).floor().toString().padLeft(2, '0');
    return '$m:$ss.$ms';
  }

  Future<void> _previewStart() async {
    if (_src == null || _busy) return;
    // 只加载一次源
    if (_player.source == null ||
        (_player.source is DeviceFileSource &&
            (_player.source as DeviceFileSource).path != _src)) {
      await _player.setSource(DeviceFileSource(_src!));
    }
    await _player.seek(Duration(milliseconds: (_start * 1000).round()));
    _previewEnd = _end;              // 到结束点自动停
    _previewing = true;
    await _player.resume();
    setState(() {});
  }

  Future<void> _stopPreview() async {
    _previewing = false;
    await _player.pause();
    setState(() {});
  }

  Future<void> _run() async {
    if (_src == null || _busy) return;
    if (_end <= _start) {
      setState(() => _log = '❌ 结束时间必须大于开始时间');
      return;
    }
    setState(() {
      _busy = true;
      _progress = 0;
      _log = '开始裁剪转码…\n';
      _outPath = null;
    });

    final dir = await AudioFFmpegService.outDir;
    final name = 'audio_${DateTime.now().millisecondsSinceEpoch}.$_fmt';
    final out = '${dir.path}/$name';

    final res = await AudioFFmpegService.trimAndConvert(
      input: _src!,
      output: out,
      startSec: _start,
      endSec: _end,
      targetExt: _fmt,
      bitrateKbps: _fmt == 'wav' || _fmt == 'flac' ? 0 : _bitrate,
      sampleRate: _sr,
      onProgress: (p) => setState(() => _progress = p),
      onLog: (l) {
        if (l.contains('Error') || l.contains('error')) {
          setState(() => _log += '$l\n');
        }
      },
    );

    setState(() {
      _player.stop();
      _busy = false;
      if (res.ok) {
        _outPath = out;
        _log += '✅ 完成: $out\n大小 ${(File(out).lengthSync() / 1024).toStringAsFixed(1)} KB';
      } else {
        _log += '❌ 失败 code=${res.returnCode}\n${res.log ?? ''}';
      }
    });
  }

  Future<void> _saveDownload() async {
    if (_outPath == null) return;
    try {
      final name = 'trim_${DateTime.now().millisecondsSinceEpoch}.$_fmt';
      final p = await DownloadSaver.saveToDownloads(
        srcPath: _outPath!,
        fileName: name,
      );
      setState(() => _log += '\n📥 已保存到下载: $p');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已保存到 Download/$name')),
        );
      }
    } catch (e) {
      setState(() => _log += '\n❌ 保存失败: $e');
    }
  }

  Widget _sliderRow(String label, double value, double max, ValueChanged<double> onCh) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(_fmtSec(value), style: const TextStyle(fontSize: 12)),
          ],
        ),
        Slider(
          value: value.clamp(0, max < 1 ? 1 : max),
          max: max < 1 ? 1 : max,
          onChanged: _busy ? null : onCh,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final has = _src != null;
    return Scaffold(
      appBar: AppBar(title: const Text('音频裁剪 · 转格式')),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: ListView(
          children: [
            ElevatedButton.icon(
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.audiotrack),
              label: const Text('选择音频文件'),
            ),
            const SizedBox(height: 12),
            if (!has)
              const Text('未选择文件')
            else
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      _sliderRow('开始', _start, _totalSec, (v) {
                        setState(() {
                          _start = v;
                          if (_end <= _start) _end = (_start + 0.1).clamp(0, _totalSec);
                        });
                      }),
                      _sliderRow('结束', _end, _totalSec, (v) {
                        setState(() {
                          _end = v;
                          if (_end <= _start) _start = (_end - 0.1).clamp(0, _totalSec);
                        });
                      }),
                      Row(
                        children: [
                          TextButton.icon(
                            onPressed: _previewStart,
                            icon: const Icon(Icons.play_arrow, size: 18),
                            label: const Text('试听起点'),
                          ),
                          Text('区间 ${(_end - _start).toStringAsFixed(2)}s'),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('输出格式', style: TextStyle(fontWeight: FontWeight.w600)),
                    Wrap(
                      spacing: 8,
                      children: _formats.map((f) {
                        return ChoiceChip(
                          label: Text(f.toUpperCase()),
                          selected: _fmt == f,
                          onSelected: _busy
                              ? null
                              : (v) => setState(() => _fmt = f),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    if (_fmt != 'wav' && _fmt != 'flac')
                      Row(
                        children: [
                          const Text('码率'),
                          const SizedBox(width: 8),
                          DropdownButton<int>(
                            value: _bitrate,
                            items: const [64, 128, 192, 256, 320]
                                .map((e) => DropdownMenuItem(value: e, child: Text('${e}k')))
                                .toList(),
                            onChanged: _busy
                                ? null
                                : (v) => setState(() => _bitrate = v!),
                          ),
                        ],
                      ),
                    Row(
                      children: [
                        const Text('采样率'),
                        const SizedBox(width: 8),
                        DropdownButton<int>(
                          value: _sr,
                          items: _rates
                              .map((e) => DropdownMenuItem(value: e, child: Text('${e ~/ 1000}k')))
                              .toList(),
                          onChanged: _busy ? null : (v) => setState(() => _sr = v!),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_busy) LinearProgressIndicator(value: _progress),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy || !has ? null : _run,
                    icon: const Icon(Icons.cut),
                    label: const Text('裁剪并转码'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _outPath == null ? null : _saveDownload,
                    icon: const Icon(Icons.download),
                    label: const Text('保存到下载'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _log.isEmpty ? '日志区' : _log,
                style: const TextStyle(color: Colors.greenAccent, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }
}