import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:record/record.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tb;

import 'design.dart';
import 'glass.dart';
import 'store.dart';

/// What the voice call screen is doing right now.
enum CallPhase { listening, transcribing, thinking, speaking }

/// Turns markdown into something worth reading aloud: drops code blocks, links
/// and markdown punctuation, keeps the prose.
String speakableText(String md) {
  var s = md.replaceAll(RegExp(r'```[\s\S]*?```'), ' 代码块已省略 ');
  s = s.replaceAllMapped(RegExp(r'`([^`]*)`'), (m) => m.group(1) ?? '');
  s = s.replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '');
  s = s.replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m.group(1) ?? '');
  s = s.replaceAll(RegExp(r'https?://\S+'), ' 链接 ');
  s = s.replaceAll(RegExp(r'^\s{0,3}(#{1,6}|[-*+]|\d+\.)\s+', multiLine: true), '');
  s = s.replaceAll(RegExp(r'[>*_|~#]'), '');
  s = s.replaceAll(RegExp(r'\n{2,}'), '\n');
  s = s.replaceAll(RegExp(r'[ \t]{2,}'), ' ');
  s = s.trim();
  if (s.length > 1500) s = '${s.substring(0, 1500)}…';
  return s;
}

/// Chained-mode voice call: VAD-segmented capture → gateway transcription →
/// normal chat turn → spoken reply. Half-duplex, but the whole loop lives on
/// one screen, so talking back is just talking (or tapping to interrupt).
class VoiceCallPage extends StatefulWidget {
  const VoiceCallPage({super.key, required this.store});

  final HermesStore store;

  @override
  State<VoiceCallPage> createState() => _VoiceCallPageState();
}

class _VoiceCallPageState extends State<VoiceCallPage> with SingleTickerProviderStateMixin {
  final _rec = AudioRecorder();
  final _tts = FlutterTts();
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  StreamSubscription<Uint8List>? _sub;
  CallPhase _phase = CallPhase.listening;
  String _heard = '';
  String _reply = '';
  String? _error;
  bool _muted = false;
  bool _busy = false;
  bool _ttsReady = false;
  bool _awaitReply = false;
  bool _sawRunning = false;
  int _replyFrom = 0;

  // Utterance buffer + energy VAD state.
  final _buf = BytesBuilder(copy: false);
  final _pre = <Uint8List>[];
  bool _speech = false;
  int _silenceMs = 0;
  int _voicedMs = 0;
  int _bargeMs = 0;
  int _totalMs = 0;
  double _noise = 180;
  double _level = 0;
  DateTime _levelAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStore);
    _initTts();
    WidgetsBinding.instance.addPostFrameCallback((_) => _openMic());
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    _pulse.dispose();
    _sub?.cancel();
    _rec.stop().then((_) {}, onError: (_) {});
    _rec.dispose();
    _tts.stop();
    super.dispose();
  }

  Future<void> _initTts() async {
    try {
      await _tts.awaitSpeakCompletion(true);
      await _tts.setLanguage('zh-CN');
      await _tts.setSpeechRate(0.52);
      await _tts.setPitch(1.0);
      await _tts.setVolume(1.0);
      _ttsReady = true;
    } catch (_) {
      _ttsReady = false;
    }
  }

  void _setPhase(CallPhase p) {
    if (!mounted) return;
    setState(() => _phase = p);
    if (p == CallPhase.listening || p == CallPhase.speaking) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else if (_pulse.isAnimating) {
      _pulse.stop();
    }
  }

  void _resetUtterance() {
    _buf.clear();
    _pre.clear();
    _speech = false;
    _silenceMs = 0;
    _voicedMs = 0;
    _totalMs = 0;
    _bargeMs = 0;
  }

  Future<void> _openMic() async {
    if (_sub != null || _muted || !mounted) return;
    try {
      if (!await _rec.hasPermission()) {
        if (mounted) setState(() => _error = '需要麦克风权限');
        return;
      }
      final stream = await _rec.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
      ));
      _resetUtterance();
      _sub = stream.listen(_onPcm, onError: (_) {});
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) setState(() => _error = '无法开始录音：$e');
    }
  }

  Future<void> _closeMic() async {
    await _sub?.cancel();
    _sub = null;
    try {
      await _rec.stop();
    } catch (_) {}
  }

  void _onPcm(Uint8List chunk) {
    if (chunk.length < 2) return;
    var sum = 0;
    final n = chunk.length ~/ 2;
    for (var i = 0; i + 1 < chunk.length; i += 2) {
      final s = (chunk[i] | (chunk[i + 1] << 8)).toSigned(16);
      sum += s * s;
    }
    final rms = math.sqrt(sum / n);
    final chunkMs = chunk.length / 32.0; // 16 kHz mono 16-bit = 32 bytes per ms
    final threshold = math.max(240.0, _noise * 3.2);
    final voiced = rms > threshold;
    if (!voiced) _noise = math.max(60, _noise * 0.95 + rms * 0.05);

    final now = DateTime.now();
    if (now.difference(_levelAt).inMilliseconds > 90) {
      _levelAt = now;
      if (mounted) setState(() => _level = math.min(1.0, rms / 4000));
    }

    if (_phase == CallPhase.speaking) {
      // Barge-in: sustained speech over the reply stops it and starts a turn.
      _bargeMs = voiced ? _bargeMs + chunkMs.round() : 0;
      if (_bargeMs > 320) {
        _bargeMs = 0;
        _interruptSpeech();
      }
      return;
    }
    if (_phase != CallPhase.listening || _busy) return;

    if (!_speech) {
      if (voiced) {
        _speech = true;
        _silenceMs = 0;
        _voicedMs = 0;
        _totalMs = 0;
        for (final p in _pre) {
          _buf.add(p);
        }
        _pre.clear();
        _buf.add(chunk);
        _voicedMs += chunkMs.round();
        _totalMs += chunkMs.round();
      } else {
        _pre.add(chunk);
        if (_pre.length > 3) _pre.removeAt(0);
      }
      return;
    }

    _buf.add(chunk);
    _totalMs += chunkMs.round();
    if (voiced) {
      _voicedMs += chunkMs.round();
      _silenceMs = 0;
    } else {
      _silenceMs += chunkMs.round();
    }
    if (_silenceMs >= 850 && _voicedMs >= 220) {
      unawaited(_endUtterance());
    } else if (_totalMs > 25000) {
      unawaited(_endUtterance());
    }
  }

  Future<void> _interruptSpeech() async {
    try {
      await _tts.stop();
    } catch (_) {}
    _resetUtterance();
    _speech = true;
    _bargeMs = 0;
    if (mounted) setState(() => _reply = '');
    _setPhase(CallPhase.listening);
  }

  Future<void> _endUtterance() async {
    if (_busy) return;
    _busy = true;
    final pcm = _buf.takeBytes();
    _resetUtterance();
    await _closeMic();
    _setPhase(CallPhase.transcribing);
    try {
      final text = await widget.store.gw.api.transcribe(_wav(pcm, 16000), 'audio/wav');
      if (!mounted) return;
      if (text.isEmpty) {
        _busy = false;
        _setPhase(CallPhase.listening);
        await _openMic();
        return;
      }
      setState(() {
        _heard = text;
        _reply = '';
        _error = null;
      });
      _setPhase(CallPhase.thinking);
      _replyFrom = widget.store.items.length;
      _awaitReply = true;
      _sawRunning = false;
      final ok = await widget.store.send(text);
      if (!ok) {
        _awaitReply = false;
        _busy = false;
        if (mounted) setState(() => _error = '消息没有发出去，请检查连接');
        _setPhase(CallPhase.listening);
        await _openMic();
        return;
      }
      _sawRunning = true;
      _busy = false;
      if (!widget.store.running) _onStore();
    } catch (e) {
      if (mounted) setState(() => _error = '语音识别失败：$e');
      _busy = false;
      _awaitReply = false;
      _setPhase(CallPhase.listening);
      await _openMic();
    }
  }

  void _onStore() {
    if (!_awaitReply || !_sawRunning) return;
    if (widget.store.running) return;
    _awaitReply = false;
    _sawRunning = false;
    final parts = <String>[];
    final items = widget.store.items;
    for (var i = _replyFrom; i < items.length; i++) {
      final it = items[i];
      if (it.kind == 'assistant' && it.text.trim().isNotEmpty) parts.add(it.text.trim());
    }
    final reply = parts.isEmpty ? '（没有文字回复）' : parts.join('\n\n');
    unawaited(_speak(reply));
  }

  Future<void> _speak(String reply) async {
    if (!mounted) return;
    final clean = speakableText(reply);
    setState(() => _reply = reply);
    if (!_ttsReady || clean.isEmpty) {
      if (clean.isEmpty) setState(() => _error = '系统语音合成不可用，无法朗读回复');
      _setPhase(CallPhase.listening);
      await _openMic();
      return;
    }
    _setPhase(CallPhase.speaking);
    _resetUtterance();
    await _openMic();
    try {
      await _tts.speak(clean);
    } catch (_) {}
    if (mounted && _phase == CallPhase.speaking) {
      _resetUtterance();
      _setPhase(CallPhase.listening);
    }
  }

  Future<void> _toggleMute() async {
    _muted = !_muted;
    if (mounted) setState(() {});
    if (_muted) {
      await _closeMic();
    } else {
      await _openMic();
    }
  }

  Future<void> _hangup() async {
    await _closeMic();
    try {
      await _tts.stop();
    } catch (_) {}
    if (mounted) Navigator.of(context).maybePop();
  }

  static Uint8List _wav(Uint8List pcm, int rate) {
    final out = BytesBuilder();
    final h = ByteData(44);
    void ascii(int off, String s) {
      for (var i = 0; i < s.length; i++) {
        h.setUint8(off + i, s.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    h.setUint32(4, 36 + pcm.length, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little);
    h.setUint16(22, 1, Endian.little);
    h.setUint32(24, rate, Endian.little);
    h.setUint32(28, rate * 2, Endian.little);
    h.setUint16(32, 2, Endian.little);
    h.setUint16(34, 16, Endian.little);
    ascii(36, 'data');
    h.setUint32(40, pcm.length, Endian.little);
    out.add(h.buffer.asUint8List());
    out.add(pcm);
    return out.takeBytes();
  }

  @override
  Widget build(BuildContext context) {
    final phase = _phase;
    final status = switch (phase) {
      CallPhase.listening => _muted ? '已静音' : '正在聆听…',
      CallPhase.transcribing => '正在识别…',
      CallPhase.thinking => '思考中…',
      CallPhase.speaking => '正在说话，开口即可打断',
    };
    final tone = switch (phase) {
      CallPhase.listening => D.ok,
      CallPhase.transcribing => D.info,
      CallPhase.thinking => D.info,
      CallPhase.speaking => D.accent,
    };
    return Scaffold(
      backgroundColor: D.bg,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 16, 0),
            child: Row(children: [
              DIconBtn(icon: tb.ArrowLeft.new, size: 40, tooltip: '返回', onPressed: _hangup),
              const SizedBox(width: 4),
              Expanded(child: Text('语音通话', style: txt(17, weight: FontWeight.w600))),
              Text('半双工 · 需联网', style: txt(12, color: D.faint)),
            ]),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: DGlass(
                radius: D.rLg,
                tint: G.panelTint,
                pad: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
                child: Row(children: [
                  ic(tb.AlertTriangle.new, size: 16, color: D.danger),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_error!, style: txt(12.5, color: D.danger))),
                ]),
              ),
            ),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  AnimatedBuilder(
                    animation: _pulse,
                    builder: (context, _) {
                      final t = _pulse.isAnimating ? _pulse.value : 0.0;
                      final wave = (phase == CallPhase.listening || phase == CallPhase.speaking)
                          ? (0.35 + _level * 0.65)
                          : 0.0;
                      final spread = 18 + 34 * (wave > 0 ? (0.5 + t * 0.5) : 0.0);
                      return SizedBox(
                        width: 200,
                        height: 200,
                        child: Stack(alignment: Alignment.center, children: [
                          if (wave > 0)
                            Container(
                              width: 132 + spread,
                              height: 132 + spread,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: tone.withValues(alpha: 0.10 + 0.12 * (1 - t)),
                              ),
                            ),
                          Container(
                            width: 132,
                            height: 132,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: tone.withValues(alpha: 0.22),
                              border: Border.all(color: tone.withValues(alpha: 0.55), width: 1.5),
                            ),
                            child: Center(
                              child: ic(
                                switch (phase) {
                                  CallPhase.listening => _muted ? tb.MicrophoneOff.new : tb.Microphone.new,
                                  CallPhase.transcribing => tb.Activity.new,
                                  CallPhase.thinking => tb.Sparkles.new,
                                  CallPhase.speaking => tb.Volume3.new,
                                },
                                size: 44,
                                color: tone,
                              ),
                            ),
                          ),
                        ]),
                      );
                    },
                  ),
                  const SizedBox(height: 22),
                  Text(status, style: txt(15, color: D.muted)),
                  const SizedBox(height: 18),
                  if (_heard.isNotEmpty)
                    Text('“$_heard”', textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis,
                        style: txt(13.5, color: D.fg, height: 1.5)),
                  if (_reply.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(_reply, textAlign: TextAlign.center, maxLines: 5, overflow: TextOverflow.ellipsis,
                          style: txt(12.5, color: D.muted, height: 1.5)),
                    ),
                ]),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 26),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              DIconBtn(
                icon: _muted ? tb.MicrophoneOff.new : tb.Microphone.new,
                size: 56,
                active: _muted,
                tooltip: _muted ? '取消静音' : '静音',
                onPressed: _toggleMute,
              ),
              GestureDetector(
                onTap: _hangup,
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: D.danger),
                  child: Center(child: ic(tb.PhoneOff.new, size: 28, color: D.onAccent)),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
