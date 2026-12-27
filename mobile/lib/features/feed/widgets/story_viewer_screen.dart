import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:video_player/video_player.dart';
import '../../../data/auth_api.dart';
import '../../../data/social_api.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/user_avatar.dart';
import '../../shared/widgets/verified_badge.dart';
import '../../shared/theme/zino_colors.dart';

class StoryViewerScreen extends StatefulWidget {
  const StoryViewerScreen({
    super.key,
    required this.api,
    required this.groups,
    required this.initialGroupIndex,
    required this.onSessionExpired,
    this.onChanged,
  });

  final SocialApi api;
  final List<StoryGroup> groups;
  final int initialGroupIndex;
  final VoidCallback onSessionExpired;
  final VoidCallback? onChanged;

  @override
  State<StoryViewerScreen> createState() => _StoryViewerScreenState();
}

class _BurstParticle {
  _BurstParticle({
    required this.id,
    required this.emoji,
    required this.startX,
    required this.dx,
    required this.controller,
  });
  final int id;
  final String emoji;
  final double startX;
  final double dx;
  final AnimationController controller;
}

class _StoryViewerScreenState extends State<StoryViewerScreen>
    with TickerProviderStateMixin {
  static const Duration _imageDuration = Duration(seconds: 5);
  static const List<String> _emojis = ['❤️', '😂', '🔥', '👏', '😮'];

  late List<StoryGroup> _groups;
  late int _groupIdx;
  int _storyIdx = 0;

  AnimationController? _progressCtrl;
  VideoPlayerController? _videoCtrl;
  String? _authToken;
  bool _paused = false;
  bool _holding = false;
  bool _typing = false;
  bool _muted = false;
  bool _sendingReply = false;
  String _toast = '';
  Timer? _toastTimer;

  final _replyCtrl = TextEditingController();
  final _replyFocus = FocusNode();
  final List<_BurstParticle> _bursts = [];
  int _burstSeq = 0;
  final _rng = math.Random();

  StoryGroup get _currentGroup => _groups[_groupIdx];
  StoryItem get _currentStory => _currentGroup.stories[_storyIdx];

  @override
  void initState() {
    super.initState();
    _groups = List<StoryGroup>.from(widget.groups);
    _groupIdx = widget.initialGroupIndex.clamp(0, _groups.length - 1);
    final firstUnseen = _currentGroup.stories.indexWhere((s) => !s.viewed);
    _storyIdx = firstUnseen >= 0 ? firstUnseen : 0;
    _replyFocus.addListener(() {
      final focused = _replyFocus.hasFocus;
      if (mounted) {
        setState(() => _typing = focused);
      }
      _setPaused(focused);
    });
    _initTokenAndLoad();
  }

  Future<void> _initTokenAndLoad() async {
    _authToken = await widget.api.auth.sessions.readAccessToken();
    if (!mounted) return;
    _loadCurrentSlide();
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    _progressCtrl?.dispose();
    _videoCtrl?.dispose();
    for (final b in _bursts) {
      b.controller.dispose();
    }
    _replyCtrl.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  void _showToast(String msg) {
    _toastTimer?.cancel();
    if (!mounted) return;
    setState(() => _toast = msg);
    _toastTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _toast = '');
    });
  }

  void _loadCurrentSlide() {
    _progressCtrl?.dispose();
    _progressCtrl = null;
    _videoCtrl?.dispose();
    _videoCtrl = null;

    final story = _currentStory;
    if (!story.isOwner && !story.viewed) {
      unawaited(widget.api.markStoryViewed(story.id).catchError((_) {}));
      final updated = story.copyWith(viewed: true);
      final newStories = List<StoryItem>.from(_currentGroup.stories);
      newStories[_storyIdx] = updated;
      _groups[_groupIdx] = StoryGroup(
        userId: _currentGroup.userId,
        username: _currentGroup.username,
        displayName: _currentGroup.displayName,
        avatarUrl: _currentGroup.avatarUrl,
        isVerified: _currentGroup.isVerified,
        isSelf: _currentGroup.isSelf,
        hasUnseen: newStories.any((s) => !s.viewed),
        latestAt: _currentGroup.latestAt,
        stories: newStories,
      );
      widget.onChanged?.call();
    }

    if (story.isVideo) {
      _startVideo(story);
    } else {
      _startTimer(_imageDuration);
    }
    if (mounted) setState(() {});
  }

  void _startTimer(Duration duration) {
    _progressCtrl?.dispose();
    final ctrl = AnimationController(vsync: this, duration: duration);
    ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        _next();
      }
    });
    _progressCtrl = ctrl;
    if (!_paused && !_holding) {
      ctrl.forward();
    }
  }

  Future<void> _startVideo(StoryItem story) async {
    final uri = widget.api.auth.baseUri.resolve(story.mediaUrl);
    final ctrl = VideoPlayerController.networkUrl(
      uri,
      httpHeaders: {
        if (_authToken != null && _authToken!.isNotEmpty)
          'Authorization': 'Bearer $_authToken',
      },
    );
    _videoCtrl = ctrl;
    try {
      await ctrl.initialize();
      if (!mounted || !identical(_videoCtrl, ctrl)) {
        ctrl.dispose();
        return;
      }
      await ctrl.setVolume(_muted ? 0 : 1);
      final dur = ctrl.value.duration > Duration.zero
          ? ctrl.value.duration
          : const Duration(seconds: 15);
      _startTimer(dur);
      if (!_paused && !_holding) {
        await ctrl.play();
      }
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted && identical(_videoCtrl, ctrl)) {
        _startTimer(_imageDuration);
        setState(() {});
      }
    }
  }

  void _setPaused(bool p) {
    if (_paused == p) return;
    _paused = p;
    if (p) {
      _progressCtrl?.stop();
      _videoCtrl?.pause();
    } else if (!_holding) {
      _progressCtrl?.forward();
      _videoCtrl?.play();
    }
  }

  void _setHolding(bool h) {
    if (_holding == h) return;
    setState(() => _holding = h);
    if (h) {
      _progressCtrl?.stop();
      _videoCtrl?.pause();
    } else if (!_paused) {
      _progressCtrl?.forward();
      _videoCtrl?.play();
    }
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    _videoCtrl?.setVolume(_muted ? 0 : 1);
  }

  void _next() {
    if (_storyIdx + 1 < _currentGroup.stories.length) {
      _storyIdx++;
      _loadCurrentSlide();
    } else if (_groupIdx + 1 < _groups.length) {
      _groupIdx++;
      _storyIdx = 0;
      _loadCurrentSlide();
    } else {
      Navigator.of(context).pop();
    }
  }

  void _prev() {
    if (_storyIdx > 0) {
      _storyIdx--;
      _loadCurrentSlide();
    } else if (_groupIdx > 0) {
      _groupIdx--;
      _storyIdx = _currentGroup.stories.length - 1;
      _loadCurrentSlide();
    } else {
      _loadCurrentSlide();
    }
  }

  void _spawnBurst(String emoji) {
    final screenW = math.min(MediaQuery.of(context).size.width, 390.0);
    for (var i = 0; i < 4; i++) {
      final ctrl = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 900),
      );
      final particle = _BurstParticle(
        id: ++_burstSeq,
        emoji: emoji,
        startX: screenW * (0.22 + _rng.nextDouble() * 0.56),
        dx: (_rng.nextDouble() - 0.5) * 90,
        controller: ctrl,
      );
      ctrl.addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          ctrl.dispose();
          if (mounted) {
            setState(() => _bursts.removeWhere((p) => p.id == particle.id));
          }
        }
      });
      setState(() => _bursts.add(particle));
      ctrl.forward();
    }
  }

  Future<void> _react(String emoji) async {
    final story = _currentStory;
    if (story.isOwner) return;
    _spawnBurst(emoji);
    final isSame = story.myReaction == emoji;
    final nextReaction = isSame ? '' : emoji;
    final newStories = List<StoryItem>.from(_currentGroup.stories);
    newStories[_storyIdx] = story.copyWith(myReaction: nextReaction);
    setState(() {
      _groups[_groupIdx] = StoryGroup(
        userId: _currentGroup.userId,
        username: _currentGroup.username,
        displayName: _currentGroup.displayName,
        avatarUrl: _currentGroup.avatarUrl,
        isVerified: _currentGroup.isVerified,
        isSelf: _currentGroup.isSelf,
        hasUnseen: _currentGroup.hasUnseen,
        latestAt: _currentGroup.latestAt,
        stories: newStories,
      );
    });
    try {
      if (isSame) {
        await widget.api.removeStoryReaction(story.id);
      } else {
        await widget.api.reactToStory(story.id, emoji);
        _showToast(emoji == '❤️' ? 'Liked story' : 'Reacted $emoji');
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {}
  }

  Future<void> _sendReply() async {
    final text = _replyCtrl.text.trim();
    if (text.isEmpty || _sendingReply) return;
    final target = _currentGroup.username;
    setState(() => _sendingReply = true);
    try {
      final convo = await widget.api.createConversation(target);
      await widget.api.sendMessage(
        convo.id,
        'Replied to your story: $text',
      );
      _replyCtrl.clear();
      _replyFocus.unfocus();
      _showToast('Sent reply');
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      _showToast(e.message);
    } on SocialException catch (e) {
      _showToast(e.message);
    } catch (_) {
      _showToast('Could not send reply');
    } finally {
      if (mounted) setState(() => _sendingReply = false);
    }
  }

  Future<void> _showMoreMenu() async {
    _setPaused(true);
    final s = _currentStory;
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        actions: [
          if (s.isVideo)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(ctx).pop();
                _toggleMute();
              },
              child: Text(_muted ? 'Unmute video' : 'Mute video'),
            ),
          if (s.isOwner)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(ctx).pop();
                _deleteCurrent();
              },
              child: const Text('Delete story'),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
    if (mounted) _setPaused(false);
  }

  Future<void> _deleteCurrent() async {
    _setPaused(true);
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Delete story?'),
        content: const Text('This removes it from your story immediately.'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      _setPaused(false);
      return;
    }
    try {
      await widget.api.deleteStory(_currentStory.id);
      widget.onChanged?.call();
      if (!mounted) return;
      final remaining = List<StoryItem>.from(_currentGroup.stories)
        ..removeAt(_storyIdx);
      if (remaining.isEmpty) {
        _groups.removeAt(_groupIdx);
        if (_groups.isEmpty) {
          Navigator.of(context).pop();
          return;
        }
        if (_groupIdx >= _groups.length) _groupIdx = _groups.length - 1;
        _storyIdx = 0;
      } else {
        _groups[_groupIdx] = StoryGroup(
          userId: _currentGroup.userId,
          username: _currentGroup.username,
          displayName: _currentGroup.displayName,
          avatarUrl: _currentGroup.avatarUrl,
          isVerified: _currentGroup.isVerified,
          isSelf: _currentGroup.isSelf,
          hasUnseen: _currentGroup.hasUnseen,
          latestAt: _currentGroup.latestAt,
          stories: remaining,
        );
        if (_storyIdx >= remaining.length) _storyIdx = remaining.length - 1;
      }
      _setPaused(false);
      _loadCurrentSlide();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      _setPaused(false);
      _showToast('Could not delete story');
    }
  }

  Future<void> _openViewersSheet() async {
    _setPaused(true);
    List<StoryViewer> viewers = [];
    bool failed = false;
    try {
      viewers = await widget.api.storyViewers(_currentStory.id);
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.52,
        decoration: const BoxDecoration(
          color: Color(0xFF1C1C1E),
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0x44FFFFFF),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${viewers.length} ${viewers.length == 1 ? 'viewer' : 'viewers'}',
                    style: const TextStyle(
                      color: CupertinoColors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  GestureDetector(
                    onTap: () => Navigator.of(ctx).pop(),
                    child: const Icon(
                      LucideIcons.x,
                      color: Color(0xFFA0A0A8),
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: failed
                  ? const Center(
                      child: Text(
                        'Could not load viewers.',
                        style: TextStyle(color: Color(0xFFA0A0A8)),
                      ),
                    )
                  : viewers.isEmpty
                      ? const Center(
                          child: Text(
                            'No views yet',
                            style: TextStyle(color: Color(0xFFA0A0A8)),
                          ),
                        )
                      : ListView.builder(
                          itemCount: viewers.length,
                          itemBuilder: (_, i) {
                            final v = viewers[i];
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 9,
                              ),
                              child: Row(
                                children: [
                                  UserAvatar(
                                    username: v.username,
                                    avatarUrl: v.avatarUrl,
                                    radius: 19,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                v.displayName.isNotEmpty
                                                    ? v.displayName
                                                    : v.username,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: CupertinoColors.white,
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            if (v.isVerified) ...[
                                              const SizedBox(width: 4),
                                              const VerifiedBadge(size: 13),
                                            ],
                                          ],
                                        ),
                                        Text(
                                          '@${v.username} · ${relativeTime(v.viewedAt)}',
                                          style: const TextStyle(
                                            color: Color(0xFFA0A0A8),
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (v.emoji.isNotEmpty)
                                    Text(
                                      v.emoji,
                                      style: const TextStyle(fontSize: 20),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
    if (mounted) _setPaused(false);
  }

  @override
  Widget build(BuildContext context) {
    final g = _currentGroup;
    final s = _currentStory;
    final size = MediaQuery.sizeOf(context);
    final isDesktop = size.width >= 600;
    final topPad = isDesktop ? 4.0 : MediaQuery.of(context).padding.top;
    final bottomPad = isDesktop ? 4.0 : MediaQuery.of(context).padding.bottom;
    final chromeOpacity = _holding ? 0.0 : 1.0;

    final storyCard = GestureDetector(
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) > 450) {
          Navigator.of(context).pop();
        }
      },
      child: Container(
        color: const Color(0xFF0D0D0E),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Full-bleed media canvas
            _buildMedia(s),

            // Subtle edge scrims only for text legibility
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 112 + topPad,
              child: AnimatedOpacity(
                opacity: chromeOpacity,
                duration: const Duration(milliseconds: 160),
                child: const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x8C000000), Color(0x00000000)],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              height: 136 + bottomPad,
              child: AnimatedOpacity(
                opacity: chromeOpacity,
                duration: const Duration(milliseconds: 160),
                child: const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0x9E000000), Color(0x00000000)],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Tap zones (left 32% prev, right 68% next, hold pauses & hides chrome)
            Positioned(
              top: topPad + 76,
              bottom: bottomPad + 88,
              left: 0,
              right: 0,
              child: Row(
                children: [
                  Expanded(
                    flex: 32,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _prev,
                      onLongPressStart: (_) => _setHolding(true),
                      onLongPressEnd: (_) => _setHolding(false),
                    ),
                  ),
                  Expanded(
                    flex: 68,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _next,
                      onLongPressStart: (_) => _setHolding(true),
                      onLongPressEnd: (_) => _setHolding(false),
                    ),
                  ),
                ],
              ),
            ),

            // Bottom-left bare caption on media (no dark box)
            if (s.caption.isNotEmpty)
              Positioned(
                left: 18,
                right: 18,
                bottom: bottomPad + (s.isOwner ? 64 : 92),
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: chromeOpacity,
                    duration: const Duration(milliseconds: 160),
                    child: Text(
                      s.caption,
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        height: 1.38,
                        shadows: [
                          Shadow(
                            color: Color(0x73000000),
                            blurRadius: 8,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Top Bar — bare native chrome
            Positioned(
              top: topPad + 12,
              left: 14,
              right: 14,
              child: AnimatedOpacity(
                opacity: chromeOpacity,
                duration: const Duration(milliseconds: 160),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildProgressTrack(g.stories.length),
                    const SizedBox(height: 12),
                    _buildHeader(g, s),
                  ],
                ),
              ),
            ),

            // Bottom Bar — single clean native row
            Positioned(
              left: 14,
              right: 14,
              bottom: bottomPad + 16,
              child: AnimatedOpacity(
                opacity: chromeOpacity,
                duration: const Duration(milliseconds: 160),
                child: s.isOwner ? _buildViewersRow(s) : _buildFriendFooter(s),
              ),
            ),

            // Floating emoji burst
            ..._bursts.map((p) => AnimatedBuilder(
                  animation: p.controller,
                  builder: (_, __) {
                    final t = p.controller.value;
                    final y = 88 + t * 280;
                    final x = p.startX + p.dx * t;
                    final opacity = (1.0 - (t > 0.35 ? (t - 0.35) / 0.65 : 0))
                        .clamp(0.0, 1.0);
                    final scale =
                        t < 0.35 ? 0.7 + (t / 0.35) * 0.55 : 1.25 - t * 0.3;
                    return Positioned(
                      left: x,
                      bottom: y,
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: opacity,
                          child: Transform.scale(
                            scale: scale,
                            child: Text(
                              p.emoji,
                              style: const TextStyle(fontSize: 28),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                )),

            // Minimal centered dark pill toast
            if (_toast.isNotEmpty)
              Positioned(
                left: 0,
                right: 0,
                bottom: bottomPad + 78,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xEB181224),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _toast,
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    if (!isDesktop) {
      return CupertinoPageScaffold(
        backgroundColor: const Color(0xFF000000),
        child: storyCard,
      );
    }

    return CupertinoPageScaffold(
      backgroundColor: const Color(0xFF111113),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _desktopNavBtn(icon: LucideIcons.chevron_left, onTap: _prev),
              const SizedBox(width: 24),
              Container(
                constraints: const BoxConstraints(
                  maxWidth: 390,
                  maxHeight: 800,
                ),
                width: (size.height - 36) * (390 / 800),
                height: size.height - 36,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(34),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x8C000000),
                      blurRadius: 60,
                      offset: Offset(0, 24),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(34),
                  child: storyCard,
                ),
              ),
              const SizedBox(width: 24),
              _desktopNavBtn(icon: LucideIcons.chevron_right, onTap: _next),
            ],
          ),
        ),
      ),
    );
  }

  Widget _desktopNavBtn({required IconData icon, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFF1C1C1E),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0x1FFFFFFF)),
        ),
        child: Icon(icon, color: const Color(0xD9FFFFFF), size: 20),
      ),
    );
  }

  Widget _buildMedia(StoryItem s) {
    if (s.isVideo) {
      final vc = _videoCtrl;
      if (vc == null || !vc.value.isInitialized) {
        return const ColoredBox(
          color: Color(0xFF141416),
          child: Center(
            child: CupertinoActivityIndicator(color: CupertinoColors.white),
          ),
        );
      }
      return FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: vc.value.size.width > 0 ? vc.value.size.width : 1,
          height: vc.value.size.height > 0 ? vc.value.size.height : 1,
          child: VideoPlayer(vc),
        ),
      );
    }
    final url = widget.api.auth.baseUri.resolve(s.mediaUrl).toString();
    return ColoredBox(
      color: const Color(0xFF141416),
      child: Image.network(
        url,
        headers: {
          if (_authToken != null && _authToken!.isNotEmpty)
            'Authorization': 'Bearer $_authToken',
        },
        fit: BoxFit.cover,
        loadingBuilder: (_, child, progress) => progress == null
            ? child
            : const Center(
                child: CupertinoActivityIndicator(color: CupertinoColors.white),
              ),
        errorBuilder: (_, __, ___) => const Center(
          child: Text(
            'Story unavailable',
            style: TextStyle(color: Color(0x6BFFFFFF), fontSize: 13),
          ),
        ),
      ),
    );
  }

  Widget _buildProgressTrack(int count) {
    return Row(
      children: List.generate(count, (i) {
        return Expanded(
          child: Container(
            height: 2,
            margin: EdgeInsets.only(right: i == count - 1 ? 0 : 4),
            decoration: BoxDecoration(
              color: const Color(0x52FFFFFF),
              borderRadius: BorderRadius.circular(2),
            ),
            clipBehavior: Clip.antiAlias,
            child: i < _storyIdx
                ? const ColoredBox(color: CupertinoColors.white)
                : i == _storyIdx && _progressCtrl != null
                    ? AnimatedBuilder(
                        animation: _progressCtrl!,
                        builder: (_, __) => FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: _progressCtrl!.value,
                          child: const ColoredBox(color: CupertinoColors.white),
                        ),
                      )
                    : const SizedBox.shrink(),
          ),
        );
      }),
    );
  }

  Widget _buildHeader(StoryGroup g, StoryItem s) {
    final name = s.isOwner
        ? 'Your story'
        : (g.displayName.isNotEmpty ? g.displayName : g.username);
    return Row(
      children: [
        UserAvatar(
          username: g.username,
          avatarUrl: g.avatarUrl,
          radius: 16,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: CupertinoColors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!s.isOwner && g.isVerified) ...[
                const SizedBox(width: 4),
                const VerifiedBadge(size: 13),
              ],
              const SizedBox(width: 6),
              Text(
                relativeTime(s.createdAt),
                style: const TextStyle(
                  color: Color(0xA6FFFFFF),
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
        if (s.isOwner || s.isVideo)
          _bareIconBtn(
            icon: LucideIcons.ellipsis,
            size: 20,
            onTap: _showMoreMenu,
          ),
        _bareIconBtn(
          icon: LucideIcons.x,
          size: 23,
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  Widget _bareIconBtn({
    required IconData icon,
    required double size,
    required VoidCallback onTap,
    Color color = CupertinoColors.white,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 36,
        height: 36,
        child: Center(
          child: Icon(icon, color: color, size: size),
        ),
      ),
    );
  }

  Widget _buildFriendFooter(StoryItem s) {
    final liked = s.myReaction == '❤️';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Emoji quick-reactions hidden until focusing reply input
        if (_typing)
          Padding(
            padding: const EdgeInsets.only(bottom: 10, left: 12, right: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: _emojis
                  .map(
                    (e) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _react(e),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Text(e, style: const TextStyle(fontSize: 24)),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: _typing
                      ? const Color(0x5C000000)
                      : const Color(0x29000000),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: _typing
                        ? CupertinoColors.white
                        : const Color(0x57FFFFFF),
                  ),
                ),
                child: CupertinoTextField(
                  controller: _replyCtrl,
                  focusNode: _replyFocus,
                  placeholder: 'Send message',
                  placeholderStyle: const TextStyle(
                    color: Color(0xCCFFFFFF),
                    fontSize: 14,
                  ),
                  style: const TextStyle(
                    color: CupertinoColors.white,
                    fontSize: 14,
                  ),
                  decoration: null,
                  padding: EdgeInsets.zero,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendReply(),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _bareIconBtn(
              icon: LucideIcons.heart,
              size: 23,
              color: liked ? ZinoPalette.coral : CupertinoColors.white,
              onTap: () => _react('❤️'),
            ),
            _sendingReply
                ? const SizedBox(
                    width: 36,
                    height: 36,
                    child: Center(
                      child: CupertinoActivityIndicator(
                        color: CupertinoColors.white,
                      ),
                    ),
                  )
                : _bareIconBtn(
                    icon: LucideIcons.send,
                    size: 21,
                    onTap: _sendReply,
                  ),
          ],
        ),
      ],
    );
  }

  Widget _buildViewersRow(StoryItem s) {
    final label =
        '${s.viewerCount} ${s.viewerCount == 1 ? 'viewer' : 'viewers'}';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openViewersSheet,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(
                color: Color(0xEBFFFFFF),
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const Icon(
              LucideIcons.chevron_right,
              color: Color(0xBFFFFFFF),
              size: 17,
            ),
          ],
        ),
      ),
    );
  }
}
