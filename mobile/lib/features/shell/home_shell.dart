import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:http/http.dart' as http;
import '../../data/auth_api.dart';
import '../../data/local/repo_cache.dart';
import '../../core/push_service.dart';
import '../../data/social_api.dart';
import '../auth/auth_screen.dart';
import '../auth/onboarding_screen.dart';
import '../feed/create_post_screen.dart';
import '../feed/discover_screen.dart';
import '../feed/feed_screen.dart';
import '../shared/widgets/inline_video_player.dart';
import '../chat/messages_screen.dart';
import '../notifications/notifications_screen.dart';
import '../profile/profile_screen.dart';
import '../shared/theme/zino_colors.dart';

class ParsedSseEvent {
  const ParsedSseEvent({
    required this.type,
    this.conversationId = '',
    this.messageId = '',
    this.senderId = '',
    this.isActive,
    this.lastActiveAt,
  });

  final String type;
  final String conversationId;
  final String messageId;
  final String senderId;
  final bool? isActive;
  final DateTime? lastActiveAt;
}

/// Parses a single SSE `data:` line into a [ParsedSseEvent], returning `null`
/// for comments, empty data lines, non-data lines, or malformed JSON.
ParsedSseEvent? parseSseLine(String line) {
  if (!line.startsWith('data:')) {
    return null;
  }
  final raw = line.substring(5).trim();
  if (raw.isEmpty) {
    return null;
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      return null;
    }
    return ParsedSseEvent(
      type: decoded['type'] as String? ?? '',
      conversationId: decoded['conversation_id'] as String? ?? '',
      messageId: decoded['message_id'] as String? ?? '',
      senderId: decoded['sender_id'] as String? ?? '',
      isActive: decoded['is_active'] as bool?,
      lastActiveAt:
          DateTime.tryParse(decoded['last_active_at'] as String? ?? ''),
    );
  } catch (_) {
    return null;
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.api});
  final AuthApi api;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  late final SocialApi social = SocialApi(widget.api, cache: RepoCache());
  late final Future<void> _viewerReady;
  late final StreamSubscription<DeliveryResult> _deliveries;
  final tabs = CupertinoTabController();
  final feedVersion = ValueNotifier<int>(0);
  final profileVersion = ValueNotifier<int>(0);
  final unreadNotifications = ValueNotifier<int>(0);
  final unreadMessages = ValueNotifier<int>(0);
  final messagesVersion = ValueNotifier<int>(0);
  final presenceUpdates =
      ValueNotifier<Map<String, PresenceUpdate>>(const {});
  final realtimeEvents = ValueNotifier<RealtimeEvent?>(null);

  http.Client? _sseClient;
  StreamSubscription<String>? _sseSub;
  Timer? _sseRetry;
  int _sseRetryAttempt = 0;
  String? _lastEventId;
  final math.Random _retryRng = math.Random();
  Timer? _bannerTimer;
  String _bannerTitle = '';
  String _bannerBody = '';
  String _bannerMessageId = '';
  int _bannerTab = 0;
  bool _disposed = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    tabs.addListener(_onTabChanged);
    _refreshUnread();
    _refreshUnreadMessages();
    _connectEvents();
    unawaited(_setupPush());
    social.outbox.onSessionExpired = _leaveToAuth;
    _deliveries = social.outbox.delivered.listen((result) {
      if (!mounted || _leaving) return;
      if (result.item.conversation.isEmpty) {
        feedVersion.value++;
        profileVersion.value++;
      } else {
        messagesVersion.value++;
      }
    });
    _viewerReady = _checkOnboarding();
  }

  Future<void> _checkOnboarding() async {
    try {
      final me = await social.me();
      if (!mounted || _leaving) return;
      social.cache.setActiveUser(me.userId);
      if (me.supportsDelivery && me.userId.isNotEmpty) {
        final key = 'outbox.${widget.api.baseUri.origin}.${me.userId}';
        try {
          await social.outbox.start(OutboxStore(key));
        } catch (_) {
          _showBanner(title: 'Offline sending unavailable',
              body: 'Check device storage and reopen Zino.', targetTab: 2);
        }
        if (!mounted || _leaving) return;
      }
      if (me.onboarded) return;
      await Navigator.of(context, rootNavigator: true).push(
        CupertinoPageRoute(
          fullscreenDialog: true,
          builder: (ctx) => OnboardingScreen(
            api: social,
            initialProfile: me,
            onSessionExpired: _leaveToAuth,
            onFinished: () {
              Navigator.of(ctx).pop();
              feedVersion.value++;
              profileVersion.value++;
            },
          ),
        ),
      );
    } catch (_) {
      // Best-effort check; widget tests or offline startup skip gracefully.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(social.outbox.flush());
      _connectEvents();
      _refreshUnreadMessages();
      _refreshUnread();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _sseRetry?.cancel();
      _sseSub?.cancel();
      _sseClient?.close();
      _sseSub = null;
      _sseClient = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    unawaited(_deliveries.cancel());
    unawaited(social.outbox.stop());
    _sseRetry?.cancel();
    _bannerTimer?.cancel();
    _sseSub?.cancel();
    _sseClient?.close();
    unawaited(PushService.instance.stopListeners());
    tabs.removeListener(_onTabChanged);
    tabs.dispose();
    feedVersion.dispose();
    profileVersion.dispose();
    unreadNotifications.dispose();
    unreadMessages.dispose();
    messagesVersion.dispose();
    presenceUpdates.dispose();
    realtimeEvents.dispose();
    super.dispose();
  }

  Future<void> _setupPush() async {
    await PushService.instance.start(
      onTokenAvailable: (token, platform) async {
        try {
          await social.registerDevice(token, platform: platform);
        } catch (_) {
          // Best-effort device registration.
        }
      },
      onForegroundMessage: (payload) {
        if (!mounted) return;
        final target = payload.isMessage ? 2 : 3;
        if (payload.isMessage && payload.isDelete) {
          _refreshUnreadMessages();
          messagesVersion.value++;
          if (_bannerMessageId.isNotEmpty &&
              _bannerMessageId == payload.messageId) {
            _bannerTimer?.cancel();
            setState(() {
              _bannerTitle = '';
              _bannerMessageId = '';
            });
          }
          return;
        }
        if (payload.isMessage && payload.isEdit) {
          messagesVersion.value++;
          if (_bannerTitle.isNotEmpty &&
              _bannerMessageId.isNotEmpty &&
              _bannerMessageId == payload.messageId) {
            setState(() {
              _bannerTitle = payload.title;
              _bannerBody = '${payload.body} (edited)';
            });
          }
          return;
        }
        if (payload.isMessage) {
          _refreshUnreadMessages();
          messagesVersion.value++;
        } else {
          _refreshUnread();
        }
        _showBanner(
          title: payload.title,
          body: payload.body,
          targetTab: target,
          messageId: payload.messageId,
        );
      },
      onNotificationOpened: (payload) {
        if (!mounted) return;
        tabs.index = payload.isMessage ? 2 : 3;
        if (payload.isMessage) {
          messagesVersion.value++;
          _refreshUnreadMessages();
        } else {
          _refreshUnread();
        }
      },
    );
  }

  void _showBanner({
    required String title,
    required String body,
    required int targetTab,
    String messageId = '',
  }) {
    if (!mounted || tabs.index == targetTab) return;
    _bannerTimer?.cancel();
    setState(() {
      _bannerTitle = title;
      _bannerBody = body;
      _bannerTab = targetTab;
      _bannerMessageId = messageId;
    });
    _bannerTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() {
          _bannerTitle = '';
          _bannerMessageId = '';
        });
      }
    });
  }

  Future<void> _connectEvents() async {
    if (_disposed) return;
    try {
      final token = await widget.api.sessions.readAccessToken();
      if (_disposed || token == null || token.isEmpty) return;
      _sseSub?.cancel();
      _sseClient?.close();
      final client = http.Client();
      _sseClient = client;
      final req = http.Request('GET', widget.api.baseUri.resolve('/v1/events'))
        ..headers['Authorization'] = 'Bearer $token'
        ..headers['Accept'] = 'text/event-stream';
      if (_lastEventId != null && _lastEventId!.isNotEmpty) {
        req.headers['Last-Event-ID'] = _lastEventId!;
      }
      final res = await client.send(req);
      if (res.statusCode != 200) {
        _scheduleSseRetry();
        return;
      }
      _sseRetryAttempt = 0;
      social.outbox.connected();
      _sseSub = res.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            _handleSseLine,
            onError: (_) => _scheduleSseRetry(),
            onDone: _scheduleSseRetry,
          );
    } catch (_) {
      _scheduleSseRetry();
    }
  }

  void _scheduleSseRetry() {
    if (_disposed) return;
    _sseRetry?.cancel();
    // Exponential backoff: 2s, 4s, 8s, 16s, 32s, capped at 60s, with jitter.
    final baseSeconds = math.min(60, 2 * (1 << math.min(_sseRetryAttempt, 5)));
    _sseRetryAttempt++;
    final jitterMs = _retryRng.nextInt(750);
    _sseRetry = Timer(
      Duration(seconds: baseSeconds, milliseconds: jitterMs),
      _connectEvents,
    );
  }

  void _handleSseLine(String line) {
    if (line.startsWith('id:')) {
      final id = line.substring(3).trim();
      if (id.isNotEmpty) _lastEventId = id;
      return;
    }
    final parsed = parseSseLine(line);
    if (parsed == null) return;
    final type = parsed.type;
    final messageId = parsed.messageId;
    final conversationId = parsed.conversationId;
    final senderId = parsed.senderId;
    if (type == 'message.new' ||
        type == 'message.updated' ||
        type == 'message.reaction' ||
        type == 'message.read' ||
        type == 'typing') {
      realtimeEvents.value = RealtimeEvent(
        type: type,
        conversationId: conversationId,
        messageId: messageId,
        senderId: senderId,
      );
    }
    if (type == 'message.new') {
      _refreshUnreadMessages();
      messagesVersion.value++;
      _showBanner(
        title: 'New message',
        body: 'Tap to open Messages',
        targetTab: 2,
        messageId: messageId,
      );
    } else if (type == 'message.updated') {
      _refreshUnreadMessages();
      messagesVersion.value++;
      if (_bannerMessageId.isNotEmpty && _bannerMessageId == messageId) {
        _bannerTimer?.cancel();
        setState(() {
          _bannerTitle = '';
          _bannerMessageId = '';
        });
      }
    } else if (type == 'message.read') {
      _refreshUnreadMessages();
    } else if (type == 'presence') {
      if (senderId.isNotEmpty && parsed.isActive != null) {
        presenceUpdates.value = {
          ...presenceUpdates.value,
          senderId: PresenceUpdate(
            userId: senderId,
            isActive: parsed.isActive!,
            lastActiveAt: parsed.lastActiveAt,
          ),
        };
      }
    } else if (type == 'notification.new') {
      _refreshUnread();
      _showBanner(
        title: 'New activity',
        body: 'Someone interacted with your account',
        targetTab: 3,
      );
    }
  }

  void _onTabChanged() {
    if (tabs.index != 3) _refreshUnread();
    if (tabs.index != 2) _refreshUnreadMessages();
    if (tabs.index == 2) messagesVersion.value++;
  }

  Future<void> _refreshUnread() async {
    try {
      final count = await social.unreadNotifications();
      if (mounted) unreadNotifications.value = count;
    } catch (_) {
      // Best-effort badge.
    }
  }

  Future<void> _refreshUnreadMessages() async {
    try {
      final count = await social.unreadMessages();
      if (mounted) unreadMessages.value = count;
    } catch (_) {
      // Best-effort badge.
    }
  }

  void _leaveToAuth() {
    if (!mounted || _leaving) return;
    _leaving = true;
    unawaited(social.outbox.stop(clear: true));
    unawaited(PushService.instance.takeCurrentToken().then((token) async {
      if (token != null && token.isNotEmpty) {
        try {
          await social.unregisterDevice(token);
        } catch (_) {
          // Best-effort cleanup on sign-out.
        }
      }
    }));
    social.clearImageCache();
    InlineVideoPlayer.clearCache();
    unawaited(social.clearCache());
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      CupertinoPageRoute(builder: (_) => AuthScreen(api: widget.api)),
      (route) => false,
    );
  }

  void _onPosted() {
    feedVersion.value++;
    profileVersion.value++;
    tabs.index = 0;
  }

  Future<void> _openCreatePost() async {
    await Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (ctx) => CreatePostScreen(
          api: social,
          showCloseButton: true,
          onPosted: () {
            Navigator.of(ctx).pop();
            _onPosted();
          },
          onSessionExpired: _leaveToAuth,
        ),
      ),
    );
  }

  Widget _badgedIcon(
    IconData icon,
    String label,
    ValueNotifier<int> counter,
    Key badgeKey,
    ZinoPalette palette,
  ) {
    return Semantics(
      label: label,
      child: ValueListenableBuilder<int>(
        valueListenable: counter,
        builder: (context, count, child) => Stack(
          clipBehavior: Clip.none,
          children: [
            child!,
            if (count > 0)
              Positioned(
                right: -6,
                top: -4,
                child: Container(
                  key: badgeKey,
                  constraints:
                      const BoxConstraints(minWidth: 16, minHeight: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: ZinoPalette.coral,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: palette.surface, width: 1.5),
                  ),
                  child: Text(
                    count > 99 ? '99+' : '$count',
                    style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800),
                  ),
                ),
              ),
          ],
        ),
        child: Icon(icon),
      ),
    );
  }

  Widget _buildTab(int index) {
    switch (index) {
      case 0:
        return FeedScreen(
          api: social,
          viewerReady: _viewerReady,
          onSessionExpired: _leaveToAuth,
          refreshSignal: feedVersion,
          onOpenDiscover: () => tabs.index = 1,
          onOpenCreate: _openCreatePost,
        );
      case 1:
        return DiscoverScreen(
          api: social,
          onSessionExpired: _leaveToAuth,
          onFollowChanged: () {
            feedVersion.value++;
            profileVersion.value++;
          },
        );
      case 2:
        return MessagesScreen(
          api: social,
          onSessionExpired: _leaveToAuth,
          refreshSignal: messagesVersion,
          presenceUpdates: presenceUpdates,
          realtimeEvents: realtimeEvents,
          onUnreadChanged: (count) => unreadMessages.value = count,
        );
      case 3:
        return NotificationsScreen(
          api: social,
          onSessionExpired: _leaveToAuth,
          onUnreadChanged: (count) => unreadNotifications.value = count,
        );
      default:
        return ProfileScreen(
          api: social,
          onSessionExpired: _leaveToAuth,
          refreshSignal: profileVersion,
        );
    }
  }

  Widget _sidebarItem({
    required ZinoPalette palette,
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
    ValueNotifier<int>? badge,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: active
                ? ZinoPalette.coral.withValues(alpha: 0.12)
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 21,
                color: active ? ZinoPalette.coral : palette.text,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                    color: active ? ZinoPalette.coral : palette.text,
                  ),
                ),
              ),
              if (badge != null)
                ValueListenableBuilder<int>(
                  valueListenable: badge,
                  builder: (_, count, __) {
                    if (count <= 0) return const SizedBox.shrink();
                    return Container(
                      constraints: const BoxConstraints(minWidth: 20),
                      height: 20,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: ZinoPalette.coral,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        count > 99 ? '99+' : '$count',
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopLayout(ZinoPalette palette) {
    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      child: Row(
        children: [
          Container(
            width: 228,
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border(right: BorderSide(color: palette.border)),
            ),
            child: SafeArea(
              child: ListenableBuilder(
                listenable: tabs,
                builder: (_, __) {
                  final active = tabs.index;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 22, 16, 20),
                        child: Row(
                          children: [
                            const ZinoMark(size: 30),
                            const SizedBox(width: 10),
                            Text(
                              'Zino',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                                color: palette.text,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _sidebarItem(
                        palette: palette,
                        icon: LucideIcons.house,
                        label: 'Feed',
                        active: active == 0,
                        onTap: () => tabs.index = 0,
                      ),
                      _sidebarItem(
                        palette: palette,
                        icon: LucideIcons.search,
                        label: 'Discover',
                        active: active == 1,
                        onTap: () => tabs.index = 1,
                      ),
                      _sidebarItem(
                        palette: palette,
                        icon: LucideIcons.message_circle,
                        label: 'Messages',
                        active: active == 2,
                        badge: unreadMessages,
                        onTap: () => tabs.index = 2,
                      ),
                      _sidebarItem(
                        palette: palette,
                        icon: LucideIcons.bell,
                        label: 'Activity',
                        active: active == 3,
                        badge: unreadNotifications,
                        onTap: () => tabs.index = 3,
                      ),
                      _sidebarItem(
                        palette: palette,
                        icon: LucideIcons.square_plus,
                        label: 'Create',
                        active: false,
                        onTap: _openCreatePost,
                      ),
                      _sidebarItem(
                        palette: palette,
                        icon: LucideIcons.user,
                        label: 'Profile',
                        active: active == 4,
                        onTap: () => tabs.index = 4,
                      ),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 8, 16, 18),
                        child: Text(
                          'Zino Web',
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textMuted,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: tabs,
              builder: (_, __) {
                final idx = tabs.index;
                final double maxW = switch (idx) {
                  0 => 540, // Feed (Instagram Web sweet spot)
                  1 => 680, // Discover
                  2 => double.infinity, // Messages uses full width
                  3 => 620, // Activity
                  _ => 820, // Profile
                };
                return ColoredBox(
                  color: palette.phoneBg,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxW),
                      child: IndexedStack(
                        index: idx,
                        children: List.generate(5, _buildTab),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= 840;
    final scaffold = isWide
        ? _buildDesktopLayout(palette)
        : CupertinoTabScaffold(
            controller: tabs,
            tabBar: CupertinoTabBar(
              backgroundColor: palette.tabBar,
              activeColor: ZinoPalette.coral,
              inactiveColor: palette.textMuted,
              border: Border(top: BorderSide(color: palette.border)),
              iconSize: 22,
              height: 48,
              items: [
                BottomNavigationBarItem(
                  icon: Semantics(
                    label: 'Feed',
                    child: const Icon(LucideIcons.house, size: 22),
                  ),
                ),
                BottomNavigationBarItem(
                  icon: Semantics(
                    label: 'Discover',
                    child: const Icon(LucideIcons.search, size: 22),
                  ),
                ),
                BottomNavigationBarItem(
                  icon: _badgedIcon(
                    LucideIcons.message_circle,
                    'Messages',
                    unreadMessages,
                    const ValueKey('messages-badge'),
                    palette,
                  ),
                ),
                BottomNavigationBarItem(
                  icon: _badgedIcon(
                    LucideIcons.bell,
                    'Activity',
                    unreadNotifications,
                    const ValueKey('activity-badge'),
                    palette,
                  ),
                ),
                BottomNavigationBarItem(
                  icon: Semantics(
                    label: 'Profile',
                    child: const Icon(LucideIcons.user, size: 22),
                  ),
                ),
              ],
            ),
            tabBuilder: (context, index) => _buildTab(index),
          );
    return Stack(
      children: [
        scaffold,
        if (_bannerTitle.isNotEmpty)
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 14,
            right: 14,
            child: GestureDetector(
              onTap: () {
                final target = _bannerTab;
                setState(() => _bannerTitle = '');
                tabs.index = target;
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: ZinoPalette.coral, width: 1.2),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 18,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: ZinoPalette.coral.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        _bannerTab == 2
                            ? LucideIcons.message_circle
                            : LucideIcons.bell,
                        size: 16,
                        color: ZinoPalette.coral,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _bannerTitle,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                            ),
                          ),
                          Text(
                            _bannerBody,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(LucideIcons.chevron_right,
                        size: 16, color: palette.textMuted),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
