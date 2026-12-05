import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'package:just_audio/just_audio.dart';
import '../core/audio_ffmpeg_service.dart';
import '../core/download_saver.dart';

class FfmpegAudioCutPageV2 extends StatefulWidget {
  const FfmpegAudioCutPageV2({super.key});
  @override
  State<FfmpegAudioCutPageV2> createState() => _FfmpegAudioCutPageV2State();
}

class _FfmpegAudioCutPageV2State extends State<FfmpegAudioCutPageV2> {
  // ===== 播放器：整个页面生命周期只建一次 =====
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<PlayerState>? _stateSub;
  bool _previewing = false;
  String? _loadedPath; // 已 setFilePath 的路径，避免重复加载

  // ===== 业务状态 =====
  String? _src;
  double _totalSec = 0;
  double _start = 0;
  double _end = 0;
  bool _busy = false;
  double _progress = 0;
  String _log = '';
  String? _outPath;
  int _outSizeKb = 0;

  final List<String> _formats = ['mp3', 'wav', 'm4a', 'aac', 'flac', 'ogg'];
  String _fmt = 'mp3';
  int _bitrate = 192;
  final List<int> _rates = [16000, 22050, 44100, 48000];
  int _sr = 44100;

  @override
  void initState() {
    super.initState();
    // 订阅只建一次；到 clip 结束点自动 pause，不继续解码
    _stateSub = _player.playerStateStream.listen((st) {
      if (!mounted) return;
      final pos = _player.position.inMilliseconds / 1000.0;
      if (_previewing &&
          (st.processingState == ProcessingState.completed || pos >= _end - 0.05)) {
        _player.pause();
        setState(() => _previewing = false);
      }
    });
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _player.stop();      // 先停，释放 native decoder/buffer
    _player.dispose();   // 再销毁实例
    super.dispose();
  }

  String _fmtSec(double s) {
    final m = (s ~/ 60).toString().padLeft(2, '0');
    final ss = (s % 60).floor().toString().padLeft(2, '0');
    final cs = ((s % 1) * 100).floor().toString().padLeft(2, '0');
    return '$m:$ss.$cs';
  }

  Future<void> _pick() async {
    const g = XTypeGroup(
      label: 'audio',
      extensions: ['mp3', 'wav', 'm4a', 'aac', 'flac', 'ogg', 'amr'],
      mimeTypes: ['audio/*'],
    );
    final XFile? f = await openFile(acceptedTypeGroups: [g]);
    if (f == null) return;
    final p = f.path;
    final dur = await AudioFFmpegService.probeDurationSec(p);

    // 换文件：停掉旧播放，清掉旧 source
    await _player.stop();
    _loadedPath = null;
    if (mounted) {
      setState(() {
        _src = p;
        _totalSec = dur;
        _start = 0;
        _end = dur;
        _outPath = null;
        _outSizeKb = 0;
        _previewing = false;
        _log = '已选: ${p.split(Platform.pathSeparator).last}  时长 ${dur.toStringAsFixed(1)}s';
      });
    }
  }

  // ===== 试听：源只 set 一次，之后靠 setClip + seek，不重建解码器 =====
  Future<void> _previewStart() async {
    if (_src == null || _busy) return;
    try {
      if (_loadedPath != _src) {
        await _player.setFilePath(_src!); // 只加载一次
        _loadedPath = _src;
      }
      await _player.setClip(
        start: Duration(milliseconds: (_start * 1000).round()),
        end: Duration(milliseconds: (_end * 1000).round()),
      );
      await _player.seek(Duration(milliseconds: (_start * 1000).round()));
      if (mounted) setState(() => _previewing = true);
      await _player.play();
    } catch (e) {
      if (mounted) setState(() => _log += '\n试听失败: $e');
    }
  }

  Future<void> _previewStop() async {
    await _player.pause();
    if (mounted) setState(() => _previewing = false);
  }

  Future<void> _run() async {
    if (_src == null || _busy) return;
    if (_end <= _start) {
      setState(() => _log = '❌ 结束时间必须大于开始时间');
      return;
    }
    // 裁剪期间停试听，避免 FFmpeg 占 CPU 时播放器还解码
    await _previewStop();
    await _player.stop();

    setState(() {
      _busy = true;
      _progress = 0;
      _log = '开始裁剪转码…\n';
      _outPath = null;
      _outSizeKb = 0;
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
      bitrateKbps: (_fmt == 'wav' || _fmt == 'flac') ? 0 : _bitrate,
      sampleRate: _sr,
      onProgress: (p) => setState(() => _progress = p),
      onLog: (l) {
        if (l.contains('Error') || l.contains('error')) {
          setState(() => _log += '$l\n');
        }
      },
    );

    if (res.ok) {
      final kb = (await File(out).length()) / 1024;
      if (mounted) {
        setState(() {
          _busy = false;
          _outPath = out;
          _outSizeKb = kb.round();
          _log += '✅ 完成: $out\n大小 $_outSizeKb KB';
        });
      }
    } else {
      if (mounted) {
        setState(() {
          _busy = false;
          _log += '❌ 失败 code=${res.returnCode}\n${res.log ?? ''}';
        });
      }
    }
  }

  Future<void> _saveDownload() async {
    if (_outPath == null) return;
    try {
      final name = 'trim_${DateTime.now().millisecondsSinceEpoch}.$_fmt';
      final p = await DownloadSaver.saveToDownloads(srcPath: _outPath!, fileName: name);
      if (mounted) {
        setState(() => _log += '\n📥 已保存到下载: $p');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已保存到 Download/$name')));
      }
    } catch (e) {
      if (mounted) setState(() => _log += '\n❌ 保存失败: $e');
    }
  }

  Widget _sliderRow(String label, double value, double max, ValueChanged<double> onCh) {
    final safeMax = max < 0.1 ? 0.1 : max;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          const Spacer(),
          Text(_fmtSec(value), style: const TextStyle(fontSize: 12)),
        ]),
        Slider(value: value.clamp(0, safeMax), max: safeMax, onChanged: _busy ? null : onCh),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final has = _src != null;
    return Scaffold(
      appBar: AppBar(title: const Text('音频裁剪 · just_audio 版')),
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
                      _sliderRow('开始', _start, _totalSec, (v) => setState(() {
                        _start = v;
                        if (_end <= _start) _end = (_start + 0.1).clamp(0, _totalSec);
                      })),
                      _sliderRow('结束', _end, _totalSec, (v) => setState(() {
                        _end = v;
                        if (_end <= _start) _start = (_end - 0.1).clamp(0, _totalSec);
                      })),
                      Row(children: [
                        TextButton.icon(
                          onPressed: _previewing ? _previewStop : _previewStart,
                          icon: Icon(_previewing ? Icons.pause : Icons.play_arrow, size: 18),
                          label: Text(_previewing ? '停止试听' : '试听选区'),
                        ),
                        Text('区间 ${(_end - _start).toStringAsFixed(2)}s'),
                      ]),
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
                    Wrap(spacing: 8, children: _formats.map((f) {
                      return ChoiceChip(
                        label: Text(f.toUpperCase()),
                        selected: _fmt == f,
                        onSelected: _busy ? null : (v) => setState(() => _fmt = f),
                      );
                    }).toList()),
                    const SizedBox(height: 8),
                    if (_fmt != 'wav' && _fmt != 'flac')
                      Row(children: [
                        const Text('码率'),
                        const SizedBox(width: 8),
                        DropdownButton<int>(
                          value: _bitrate,
                          items: const [64, 128, 192, 256, 320]
                              .map((e) => DropdownMenuItem(value: e, child: Text('${e}k')))
                              .toList(),
                          onChanged: _busy ? null : (v) => setState(() => _bitrate = v!),
                        ),
                      ]),
                    Row(children: [
                      const Text('采样率'),
                      const SizedBox(width: 8),
                      DropdownButton<int>(
                        value: _sr,
                        items: _rates
                            .map((e) => DropdownMenuItem(value: e, child: Text('${e ~/ 1000}k')))
                            .toList(),
                        onChanged: _busy ? null : (v) => setState(() => _sr = v!),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_busy) LinearProgressIndicator(value: _progress),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: FilledButton.icon(
                onPressed: _busy || !has ? null : _run,
                icon: const Icon(Icons.cut),
                label: const Text('裁剪并转码'),
              )),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(
                onPressed: _outPath == null ? null : _saveDownload,
                icon: const Icon(Icons.download),
                label: const Text('保存到下载'),
              )),
            ]),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(8)),
              child: Text(_log.isEmpty ? '日志区' : _log,
                  style: const TextStyle(color: Colors.greenAccent, fontSize: 11)),
            ),
          ],
        ),
      ),
    );
  }
}