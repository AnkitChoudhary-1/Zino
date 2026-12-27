import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb, Uint8List;
import 'package:audioplayers/audioplayers.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../core/platform_io.dart';
import '../../shared/theme/zino_colors.dart';

/// Compact voice-note player bubble with play/pause, progress bar, and speed toggle.
class VoiceMessageBubble extends StatefulWidget {
  const VoiceMessageBubble({
    super.key,
    required this.messageId,
    required this.bytes,
    required this.isMine,
  });

  final String messageId;
  final Uint8List? bytes;
  final bool isMine;

  @override
  State<VoiceMessageBubble> createState() => _VoiceMessageBubbleState();
}

class _VoiceMessageBubbleState extends State<VoiceMessageBubble> {
  static const _speeds = [1.0, 1.5, 2.0];

  AudioPlayer? _player;
  String? _tempPath;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<PlayerState>? _stateSub;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  bool _playing = false;
  int _speedIdx = 0;

  @override
  void dispose() {
    _posSub?.cancel();
    _durSub?.cancel();
    _stateSub?.cancel();
    _player?.dispose();
    final p = _tempPath;
    if (p != null) {
      deleteFileIfExists(p).catchError((_) {});
    }
    super.dispose();
  }

  Future<void> _ensurePlayer() async {
    if (_player != null || widget.bytes == null) return;
    if (!kIsWeb) {
      _tempPath = await writeTempFile(
        'zino_aud_${widget.messageId}.m4a',
        widget.bytes!,
      );
    }
    final player = AudioPlayer();
    _posSub = player.onPositionChanged.listen((p) {
      if (mounted) setState(() => _pos = p);
    });
    _durSub = player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _dur = d);
    });
    _stateSub = player.onPlayerStateChanged.listen((s) {
      if (!mounted) return;
      setState(() {
        _playing = s == PlayerState.playing;
        if (s == PlayerState.completed) _pos = Duration.zero;
      });
    });
    _player = player;
  }

  Future<void> _toggle() async {
    if (widget.bytes == null) return;
    await _ensurePlayer();
    final p = _player;
    if (p == null) return;
    if (_playing) {
      await p.pause();
    } else {
      await p.setPlaybackRate(_speeds[_speedIdx]);
      if (kIsWeb || _tempPath == null) {
        await p.play(BytesSource(widget.bytes!));
      } else {
        await p.play(DeviceFileSource(_tempPath!));
      }
    }
  }

  Future<void> _cycleSpeed() async {
    setState(() => _speedIdx = (_speedIdx + 1) % _speeds.length);
    await _player?.setPlaybackRate(_speeds[_speedIdx]);
  }

  String _fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final bg = widget.isMine
        ? ZinoPalette.coral
        : (palette.isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2ECEE));
    final fg = widget.isMine ? CupertinoColors.white : palette.text;
    final trackBg = widget.isMine
        ? const Color(0x44FFFFFF)
        : palette.border;
    final progress = _dur.inMilliseconds > 0
        ? (_pos.inMilliseconds / _dur.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      width: 210,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: widget.bytes == null ? null : _toggle,
            child: Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: widget.isMine
                    ? const Color(0x33FFFFFF)
                    : ZinoPalette.coral,
                shape: BoxShape.circle,
              ),
              child: widget.bytes == null
                  ? CupertinoActivityIndicator(
                      radius: 7,
                      color: widget.isMine
                          ? CupertinoColors.white
                          : CupertinoColors.white,
                    )
                  : Icon(
                      _playing ? LucideIcons.pause : LucideIcons.play,
                      size: 15,
                      color: CupertinoColors.white,
                    ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    height: 4,
                    color: trackBg,
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: progress,
                      child: Container(color: fg),
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _dur.inSeconds > 0
                          ? _fmt(_playing ? _pos : _dur)
                          : 'Voice',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: fg.withValues(alpha: 0.8),
                      ),
                    ),
                    GestureDetector(
                      onTap: _cycleSpeed,
                      child: Text(
                        '${_speeds[_speedIdx]}x',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
