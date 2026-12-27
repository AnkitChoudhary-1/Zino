import 'dart:async';
import 'dart:collection';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:video_player/video_player.dart';
import '../../../data/social_api.dart';
import '../theme/zino_colors.dart';

/// Instagram Reels-style auto-playing inline video player for feed posts.
/// Caches up to [_maxCachedControllers] initialized controllers (LRU) and
/// last playback positions so scrolling away and back resumes instantly
/// without re-buffering from the start.
class InlineVideoPlayer extends StatefulWidget {
  const InlineVideoPlayer({
    super.key,
    required this.api,
    required this.postId,
    this.mediaIndex = 0,
    this.onTapFullscreen,
  });

  final SocialApi api;
  final String postId;
  final int mediaIndex;
  final VoidCallback? onTapFullscreen;

  static const int _maxCachedControllers = 5;
  static const double _minVisibleFraction = 0.45;
  static final LinkedHashMap<String, VideoPlayerController> _controllerCache =
      LinkedHashMap<String, VideoPlayerController>();
  static final Map<String, Duration> _lastPositions = <String, Duration>{};
  static final Map<String, bool> _lastMuted = <String, bool>{};
  static String? _activeKey;

  static void clearCache() {
    for (final ctrl in _controllerCache.values) {
      ctrl.dispose();
    }
    _controllerCache.clear();
    _lastPositions.clear();
    _lastMuted.clear();
    _activeKey = null;
  }

  static void _pauseOther(String activeKey) {
    final prev = _activeKey;
    if (prev != null && prev != activeKey) {
      final prevCtrl = _controllerCache[prev];
      if (prevCtrl != null &&
          prevCtrl.value.isInitialized &&
          prevCtrl.value.isPlaying) {
        _lastPositions[prev] = prevCtrl.value.position;
        prevCtrl.pause();
      }
    }
    _activeKey = activeKey;
  }

  @override
  State<InlineVideoPlayer> createState() => _InlineVideoPlayerState();
}

class _InlineVideoPlayerState extends State<InlineVideoPlayer> {
  VideoPlayerController? _controller;
  ScrollPosition? _scrollPosition;
  bool _muted = true;
  bool _failed = false;
  bool _isVisible = false;
  bool _isTabActive = true;
  bool _isRouteCurrent = true;
  bool _visibilityScheduled = false;

  String get _cacheKey => '${widget.postId}#${widget.mediaIndex}';

  @override
  void initState() {
    super.initState();
    _muted = InlineVideoPlayer._lastMuted[_cacheKey] ?? true;
    final cached = InlineVideoPlayer._controllerCache.remove(_cacheKey);
    if (cached != null && cached.value.isInitialized) {
      // Refresh LRU order and resume immediately once visibility is checked.
      InlineVideoPlayer._controllerCache[_cacheKey] = cached;
      _controller = cached;
      cached.setVolume(_muted ? 0 : 1);
      _scheduleVisibilityCheck();
    } else {
      unawaited(_init());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isTabActive = TickerMode.valuesOf(context).enabled;
    _isRouteCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final newScroll = Scrollable.maybeOf(context)?.position;
    if (newScroll != _scrollPosition) {
      _scrollPosition?.removeListener(_updateVisibility);
      _scrollPosition = newScroll;
      _scrollPosition?.addListener(_updateVisibility);
    }
    _scheduleVisibilityCheck();
  }

  @override
  void didUpdateWidget(covariant InlineVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId ||
        oldWidget.mediaIndex != widget.mediaIndex) {
      _detachController('${oldWidget.postId}#${oldWidget.mediaIndex}');
      _failed = false;
      _muted = InlineVideoPlayer._lastMuted[_cacheKey] ?? true;
      final cached = InlineVideoPlayer._controllerCache.remove(_cacheKey);
      if (cached != null && cached.value.isInitialized) {
        InlineVideoPlayer._controllerCache[_cacheKey] = cached;
        _controller = cached;
        cached.setVolume(_muted ? 0 : 1);
        _scheduleVisibilityCheck();
      } else {
        _controller = null;
        unawaited(_init());
      }
    }
  }

  void _scheduleVisibilityCheck() {
    if (_visibilityScheduled) return;
    _visibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      if (mounted) _updateVisibility();
    });
  }

  void _updateVisibility() {
    if (!mounted) return;
    final shouldBeVisible = _computeVisibility();
    _isVisible = shouldBeVisible;
    _syncPlayback();
  }

  bool _computeVisibility() {
    if (!_isTabActive || !_isRouteCurrent) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.height <= 0) {
      return false;
    }
    final viewportObj =
        _scrollPosition?.context.storageContext.findRenderObject();
    if (viewportObj is! RenderBox || !viewportObj.hasSize) {
      return true;
    }
    final top = box.localToGlobal(Offset.zero, ancestor: viewportObj).dy;
    final bottom = top + box.size.height;
    final vpHeight = viewportObj.size.height;
    if (vpHeight <= 0) return false;
    final visibleTop = top < 0 ? 0.0 : top;
    final visibleBottom = bottom > vpHeight ? vpHeight : bottom;
    final visibleHeight = visibleBottom - visibleTop;
    if (visibleHeight <= 0) return false;
    final fraction = visibleHeight / box.size.height;
    return fraction >= InlineVideoPlayer._minVisibleFraction;
  }

  void _syncPlayback() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    if (_isVisible) {
      InlineVideoPlayer._pauseOther(_cacheKey);
      if (!c.value.isPlaying) {
        c.setVolume(_muted ? 0 : 1);
        c.play();
      }
    } else {
      if (c.value.isPlaying) {
        InlineVideoPlayer._lastPositions[_cacheKey] = c.value.position;
        c.pause();
      }
      if (InlineVideoPlayer._activeKey == _cacheKey) {
        InlineVideoPlayer._activeKey = null;
      }
    }
  }

  Future<void> _init() async {
    final key = _cacheKey;
    try {
      final token = await widget.api.auth.sessions.readAccessToken();
      final uri = widget.api.auth.baseUri.resolve(
        '/v1/posts/${Uri.encodeComponent(widget.postId)}/media/${widget.mediaIndex}',
      );
      final ctrl = VideoPlayerController.networkUrl(
        uri,
        httpHeaders: {
          if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
        },
      );
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.setVolume(_muted ? 0 : 1);
      final savedPos = InlineVideoPlayer._lastPositions[key];
      if (savedPos != null && savedPos > Duration.zero && savedPos < ctrl.value.duration) {
        await ctrl.seekTo(savedPos);
      }
      if (!mounted || key != _cacheKey) {
        _storeInCache(key, ctrl);
        ctrl.pause();
        return;
      }
      _storeInCache(key, ctrl);
      setState(() => _controller = ctrl);
      _updateVisibility();
    } catch (_) {
      if (mounted && key == _cacheKey) setState(() => _failed = true);
    }
  }

  void _storeInCache(String key, VideoPlayerController ctrl) {
    final existing = InlineVideoPlayer._controllerCache.remove(key);
    if (existing != null && !identical(existing, ctrl)) {
      existing.dispose();
    }
    InlineVideoPlayer._controllerCache[key] = ctrl;
    while (InlineVideoPlayer._controllerCache.length >
        InlineVideoPlayer._maxCachedControllers) {
      final oldestKey = InlineVideoPlayer._controllerCache.keys.first;
      final oldest = InlineVideoPlayer._controllerCache.remove(oldestKey);
      if (oldest != null && !identical(oldest, ctrl)) {
        InlineVideoPlayer._lastPositions[oldestKey] = oldest.value.position;
        oldest.dispose();
      }
    }
  }

  void _detachController(String key) {
    final c = _controller;
    if (c == null) return;
    if (c.value.isInitialized) {
      InlineVideoPlayer._lastPositions[key] = c.value.position;
      c.pause();
    }
    if (InlineVideoPlayer._activeKey == key) {
      InlineVideoPlayer._activeKey = null;
    }
    _controller = null;
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_updateVisibility);
    _scrollPosition = null;
    _detachController(_cacheKey);
    super.dispose();
  }

  void _toggleMute() {
    final c = _controller;
    if (c == null) return;
    final next = !_muted;
    c.setVolume(next ? 0 : 1);
    InlineVideoPlayer._lastMuted[_cacheKey] = next;
    setState(() => _muted = next);
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (_failed) {
      return Container(
        height: 280,
        color: const Color(0xFF181224),
        alignment: Alignment.center,
        child: const Text(
          'Video unavailable',
          style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 13),
        ),
      );
    }
    if (c == null || !c.value.isInitialized) {
      return Container(
        height: 300,
        color: const Color(0xFF181224),
        alignment: Alignment.center,
        child: const CupertinoActivityIndicator(color: CupertinoColors.white),
      );
    }
    final ratio = c.value.aspectRatio.clamp(0.56, 1.91);
    final isWide = MediaQuery.sizeOf(context).width >= 720;
    final playerWidget = AspectRatio(
      aspectRatio: ratio,
      child: VideoPlayer(c),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleMute,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (isWide)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 540),
              child: ColoredBox(
                color: const Color(0xFF0E0A16),
                child: Center(child: playerWidget),
              ),
            )
          else
            playerWidget,
          Positioned(
            bottom: 10,
            right: 10,
            child: GestureDetector(
              onTap: _toggleMute,
              child: Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: Color(0xAA000000),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  _muted ? LucideIcons.volume_x : LucideIcons.volume_2,
                  color: CupertinoColors.white,
                  size: 15,
                ),
              ),
            ),
          ),
          if (widget.onTapFullscreen != null)
            Positioned(
              top: 10,
              right: 10,
              child: GestureDetector(
                onTap: widget.onTapFullscreen,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xAA000000),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.maximize_2,
                          color: CupertinoColors.white, size: 12),
                      SizedBox(width: 4),
                      Text(
                        'Reel',
                        style: TextStyle(
                          color: ZinoPalette.coral,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
