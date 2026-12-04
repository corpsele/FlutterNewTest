import 'dart:io';
import 'package:flutter/material.dart';
import '../core/ffmpeg_service.dart';
import '../core/video_jobs.dart';
import '../core/media_saver.dart';

class FFmpegVideoCompressPage extends StatefulWidget {
  final File input;
  final int totalMs;

  const FFmpegVideoCompressPage({super.key, required this.input, required this.totalMs});

  @override
  State<FFmpegVideoCompressPage> createState() => _FFmpegVideoCompressPageState();
}

class _FFmpegVideoCompressPageState extends State<FFmpegVideoCompressPage> {
  // ===== 探测结果 =====
  int _srcW = 0;
  int _srcH = 0;
  double _srcFps = 0;
  int _srcRotation = 0;
  bool _probing = true;

  // ===== 参数状态 =====
  final _wCtl = TextEditingController();
  final _hCtl = TextEditingController();
  final _bitrateCtl = TextEditingController(); // kbps，空=用 CRF
  final _fpsCtl = TextEditingController();
  final _audioCtl = TextEditingController(text: '128');

  bool _keepAspect = true;
  int _rotate = 0;      // 0/90/180/270/360
  bool _hflip = false;
  bool _vflip = false;
  int _crf = 28;
  EncoderPref _encoder = EncoderPref.auto;

  // ===== 执行状态 =====
  bool _busy = false;
  double _progress = 0;
  final List<String> _logs = [];
  String? _outPath;

  static const _resPresets = <String, int?>{'保持原尺寸': null, '1920 (1080p)': 1920, '1280 (720p)': 1280, '854 (480p)': 854, '640 (360p)': 640};

  @override
  void initState() {
    super.initState();
    _audioCtl.text = '128';
    _probe();
  }

  Future<void> _probe() async {
    try {
      final m = await FFmpegService.probeInfo(widget.input.path);
      if (!mounted) return;
      setState(() {
        _srcW = m['w'] as int;
        _srcH = m['h'] as int;
        _srcFps = (m['fps'] as num).toDouble();
        _srcRotation = m['rotation'] as int;
        _wCtl.text = '$_srcW';
        _hCtl.text = '$_srcH';
        _fpsCtl.text = _srcFps > 0 ? _srcFps.toStringAsFixed(2) : '';
        _probing = false;
      });
      _log('源: ${_srcW}x$_srcH  ${_srcFps.toStringAsFixed(2)}fps  rotate=$_srcRotation');
    } catch (e) {
      if (!mounted) return;
      setState(() => _probing = false);
      _log('❌ 探测失败: $e');
    }
  }

  void _log(String s) {
    if (!mounted) return;
    final ts = DateTime.now().toIso8601String().substring(11, 19);
    setState(() => _logs.insert(0, '[$ts] $s'));
  }

  void _applyPreset(int? w) {
    if (w == null) {
      _wCtl.text = '$_srcW';
      _hCtl.text = '$_srcH';
      return;
    }
    if (_srcW <= 0) return;
    final h = (w * _srcH / _srcW).round();
    // 保证偶数（yuv420p 要求）
    setState(() {
      _wCtl.text = '$w';
      _hCtl.text = '${h - (h % 2)}';
    });
  }

  String get _summary {
    final w = int.tryParse(_wCtl.text) ?? 0;
    final h = int.tryParse(_hCtl.text) ?? 0;
    final br = int.tryParse(_bitrateCtl.text) ?? 0;
    final fps = double.tryParse(_fpsCtl.text) ?? 0;
    final sizeText = (w > 0 && h > 0) ? '${w}x$h' : '原尺寸';
    final brText = br > 0 ? '${br}kbps' : 'CRF $_crf';
    final fpsText = fps > 0 ? '${fps.toStringAsFixed(2)}fps' : '原帧率';
    final rotText = _rotate == 0 ? '' : ' · 旋转$_rotate°';
    final flip = [
      if (_hflip) '左右镜像',
      if (_vflip) '上下翻转',
    ].join('+');
    return '$sizeText · $brText · $fpsText$rotText${flip.isNotEmpty ? ' · $flip' : ''}';
  }

  Future<void> _doCompress() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _outPath = null;
    });

    final od = await FFmpegService.outDir;
    final base = widget.input.path
        .split(Platform.pathSeparator)
        .last
        .replaceAll(RegExp(r'\.[^.]+$'), '');
    final o = '${od.path}/${base}_c_${DateTime.now().millisecondsSinceEpoch}.mp4';

    _log('▶ 压缩开始');
    _log('参数: $_summary');
    _log('命令请参见下方 ffmpeg 输出');

    final r = await VideoJobs.compressAdvanced(
      input: widget.input.path,
      output: o,
      totalMs: widget.totalMs,
      encoder: _encoder,
      width: int.tryParse(_wCtl.text),
      height: int.tryParse(_hCtl.text),
      bitrateKbps: int.tryParse(_bitrateCtl.text),
      fps: double.tryParse(_fpsCtl.text)?.round(),
      rotateDeg: _rotate,
      hflip: _hflip,
      vflip: _vflip,
      crf: _crf,
      audioKbps: int.tryParse(_audioCtl.text) ?? 128,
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
    _log(r.ok ? '✅ 完成: $o' : '❌ 失败: ${r.message}');
  }

  Future<void> _saveToDownloads() async {
    if (_outPath == null) return;
    try {
      final id = await MediaSaver.saveToDownloads(
        path: _outPath!,
        fileName: _outPath!.split(Platform.pathSeparator).last,
        mime: 'video/mp4',
      );
      _log('📥 已存入 Download: $id');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已保存到「下载」目录')),
        );
      }
    } catch (e) {
      _log('❌ 保存失败: $e');
    }
  }

  Future<void> _saveToGallery() async {
    if (_outPath == null) return;
    try {
      final id = await MediaSaver.save(path: _outPath!, kind: 'video');
      _log('📥 已存入相册: $id');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已保存到相册')),
        );
      }
    } catch (e) {
      _log('❌ 保存失败: $e');
    }
  }

  @override
  void dispose() {
    _wCtl.dispose();
    _hCtl.dispose();
    _bitrateCtl.dispose();
    _fpsCtl.dispose();
    _audioCtl.dispose();
    super.dispose();
  }

  // ================= UI =================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('高级压缩')),
      body: SafeArea(
        child: _probing
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sourceCard(),
              const SizedBox(height: 8),
              _resolutionCard(),
              const SizedBox(height: 8),
              _rateCard(),
              const SizedBox(height: 8),
              _transformCard(),
              const SizedBox(height: 8),
              _encoderCard(),
              const SizedBox(height: 8),
              _summaryCard(),
              const SizedBox(height: 8),
              _actionArea(),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- 源信息 ----------
  Widget _sourceCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('源视频', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              '${_srcW}x$_srcH · ${_srcFps.toStringAsFixed(2)}fps · '
                  '${(widget.totalMs / 1000).toStringAsFixed(1)}s · rotate=$_srcRotation',
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 2),
            Text(
              widget.input.path.split(Platform.pathSeparator).last,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 分辨率 ----------
  Widget _resolutionCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('分辨率',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const Spacer(),
                DropdownButtonHideUnderline(
                  child: DropdownButton<int?>(
                    value: null,
                    hint: const Text('预设'),
                    isDense: true,
                    items: _resPresets.keys
                        .map((k) => DropdownMenuItem<int?>(
                      value: _resPresets[k],
                      child: Text(k),
                    ))
                        .toList(),
                    onChanged: _busy ? null : (v) => _applyPreset(v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _wCtl,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: '宽', isDense: true, border: OutlineInputBorder()),
                    onChanged: (s) {
                      if (_keepAspect) {
                        final w = int.tryParse(s);
                        if (w != null && w > 0 && _srcW > 0) {
                          final h = (w * _srcH / _srcW).round();
                          _hCtl.text = '${h - (h % 2)}';
                        }
                      }
                      setState(() {});
                    },
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Text('×'),
                ),
                Expanded(
                  child: TextField(
                    controller: _hCtl,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: '高', isDense: true, border: OutlineInputBorder()),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            SwitchListTile(
              value: _keepAspect,
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('锁定宽高比（改宽自动算高）',
                  style: TextStyle(fontSize: 13)),
              onChanged: _busy ? null : (v) => setState(() => _keepAspect = v),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 码率 / 帧率 ----------
  Widget _rateCard() {
    final useBitrate = (int.tryParse(_bitrateCtl.text) ?? 0) > 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('码率 / 帧率',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            TextField(
              controller: _bitrateCtl,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: '视频码率 (kbps)',
                isDense: true,
                border: const OutlineInputBorder(),
                helperText: useBitrate
                    ? '固定码率模式（ABR）'
                    : '留空 = 质量模式 CRF $_crf，推荐',
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (!useBitrate) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('CRF: ', style: TextStyle(fontSize: 13)),
                  Text('$_crf',
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                  Expanded(
                    child: Slider(
                      value: _crf.toDouble(),
                      min: 18,
                      max: 36,
                      divisions: 18,
                      label: '$_crf',
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _crf = v.round()),
                    ),
                  ),
                ],
              ),
              Text(
                _crf <= 22 ? '高质量 · 文件大' : (_crf <= 28 ? '平衡（推荐）' : '高压缩 · 画质损失'),
                style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _fpsCtl,
                    enabled: !_busy,
                    keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: '帧率 fps',
                      isDense: true,
                      border: OutlineInputBorder(),
                      helperText: '留空=原帧率',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _audioCtl,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '音频 kbps',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 旋转 / 镜像 ----------
  Widget _transformCard() {
    const opts = <int, String>{
      0: '不旋转 (0°/360°)',
      90: '90° 顺时针',
      180: '180°',
      270: '270° 顺时针',
      360: '360°（等同 0°）',
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('旋转 / 翻转',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              children: opts.entries.map((e) {
                return ChoiceChip(
                  label: Text(e.value, style: const TextStyle(fontSize: 12)),
                  selected: _rotate == e.key,
                  onSelected: _busy ? null : (_) => setState(() => _rotate = e.key),
                );
              }).toList(),
            ),
            SwitchListTile(
              value: _hflip,
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('水平镜像（左右翻转）', style: TextStyle(fontSize: 13)),
              onChanged: _busy ? null : (v) => setState(() => _hflip = v),
            ),
            SwitchListTile(
              value: _vflip,
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('垂直翻转（上下颠倒）', style: TextStyle(fontSize: 13)),
              onChanged: _busy ? null : (v) => setState(() => _vflip = v),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 编码器 ----------
  // Widget _encoderCard() {
  //   return Card(
  //     child: Padding(
  //       padding: const EdgeInsets.all(12),
  //       child: Row(
  //         children: [
  //           const Text('编码器:', style: TextStyle(fontWeight: FontWeight.w600)),
  //           const SizedBox(width: 10),
  //           Container(
  //             padding: const EdgeInsets.symmetric(horizontal: 10),
  //
  //             decoration: BoxDecoration(
  //               border: Border.all(color: Colors.grey.shade400),
  //               borderRadius: BorderRadius.circular(8),
  //             ),
  //             child: DropdownButtonHideUnderline(
  //               child: DropdownButton<EncoderPref>(
  //                 value: _encoder,
  //                 isDense: true,
  //                 onChanged:
  //                 _busy ? null : (v) => setState(() => _encoder = v!),
  //                 items: const [
  //                   DropdownMenuItem(value: EncoderPref.auto, child: Text('自动')),
  //                   DropdownMenuItem(
  //                       value: EncoderPref.hardware, child: Text('硬编')),
  //                   DropdownMenuItem(
  //                       value: EncoderPref.software,
  //                       child: Text('软编 libx264（GPL）')),
  //                   DropdownMenuItem(
  //                       value: EncoderPref.softwareMpeg4,
  //                       child: Text('软编 mpeg4（LGPL）')),
  //                 ],
  //               ),
  //             ),
  //           ),
  //           const SizedBox(width: 8),
  //           Expanded(
  //             child: Text(
  //               Platform.isIOS
  //                   ? '硬编=VideoToolbox'
  //                   : '硬编=MediaCodec；mpeg4 兼容性最好但压缩率低',
  //               style:
  //               TextStyle(fontSize: 11, color: Colors.grey.shade700),
  //             ),
  //           ),
  //         ],
  //       ),
  //     ),
  //   );
  // }

  Widget _encoderCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 第一行：标题 + 下拉框
            Row(
              children: [
                const Text(
                  '编码器:',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade400),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<EncoderPref>(
                        value: _encoder,
                        isDense: true,
                        isExpanded: true,
                        onChanged: _busy
                            ? null
                            : (v) => setState(() => _encoder = v!),
                        items: const [
                          DropdownMenuItem(
                            value: EncoderPref.auto,
                            child: Text(
                              '自动',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          DropdownMenuItem(
                            value: EncoderPref.hardware,
                            child: Text(
                              '硬编',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          DropdownMenuItem(
                            value: EncoderPref.software,
                            child: Text(
                              '软编 libx264（GPL）',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          DropdownMenuItem(
                            value: EncoderPref.softwareMpeg4,
                            child: Text(
                              '软编 mpeg4（LGPL）',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // 第二行：说明文字，独占一行
            Text(
              Platform.isIOS
                  ? '硬编=VideoToolbox；mpeg4 兼容性最好但压缩率低'
                  : '硬编=MediaCodec；mpeg4 兼容性最好但压缩率低',
              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 参数摘要 ----------
  Widget _summaryCard() {
    final estSec = widget.totalMs / 1000 *
        ((double.tryParse(_fpsCtl.text) ?? _srcFps) > 0 &&
            double.tryParse(_fpsCtl.text) != null
            ? 1.0
            : 1.0);
    return Card(
        color: Colors.indigo.shade50,
        child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                const Text('输出预览',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(_summary, style: const TextStyle(fontSize: 12)),

    Text(
    '预计耗时取决于设备与分辨率，硬编更快',
    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
    ),
    ],
    ),
    ),
    );
  }

  // ---------- 执行区 ----------
  Widget _actionArea() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: _progress, minHeight: 8),
        ),
        Text('${(_progress * 100).toStringAsFixed(1)}%',
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy ? null : _doCompress,
          icon: const Icon(Icons.compress),
          label: Text(_busy ? '压缩中…' : '开始压缩'),
        ),
        if (_outPath != null) ...[
          const SizedBox(height: 8),
          Container(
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
                  '✅ ${_outPath!.split(Platform.pathSeparator).last}',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saveToDownloads,
                        icon: const Icon(Icons.download, size: 18),
                        label: const Text('保存到下载'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _saveToGallery,
                        icon: const Icon(Icons.photo_library, size: 18),
                        label: const Text('保存到相册'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        SizedBox(
          height: 220,
          child: Container(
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
    );
  }
}