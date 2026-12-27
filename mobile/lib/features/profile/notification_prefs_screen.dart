import 'package:cupertino_ui/cupertino_ui.dart';
import '../../data/auth_api.dart';
import '../../data/social_api.dart';
import '../shared/theme/zino_colors.dart';

/// Manage which push & live notifications Zino sends.
class NotificationPrefsScreen extends StatefulWidget {
  const NotificationPrefsScreen({
    super.key,
    required this.api,
    required this.onSessionExpired,
  });

  final SocialApi api;
  final VoidCallback onSessionExpired;

  @override
  State<NotificationPrefsScreen> createState() =>
      _NotificationPrefsScreenState();
}

class _NotificationPrefsScreenState extends State<NotificationPrefsScreen> {
  Map<String, bool> prefs = {
    'likes': true,
    'comments': true,
    'follows': true,
    'dms': true,
  };
  bool loading = true;
  String notice = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final loaded = await widget.api.notificationPrefs();
      if (!mounted) return;
      setState(() {
        prefs = loaded;
        loading = false;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          notice = 'Could not load notification preferences.';
        });
      }
    }
  }

  Future<void> _toggle(String key, bool value) async {
    final prev = prefs[key] ?? true;
    setState(() {
      prefs = {...prefs, key: value};
      notice = '';
    });
    try {
      final updated = await widget.api.updateNotificationPrefs({key: value});
      if (mounted) setState(() => prefs = updated);
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) {
        setState(() {
          prefs = {...prefs, key: prev};
          notice = 'Could not save preference.';
        });
      }
    }
  }

  Widget _tile(ZinoPalette palette, String key, String title, String subtitle) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: palette.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          CupertinoSwitch(
            value: prefs[key] ?? true,
            activeTrackColor: ZinoPalette.coral,
            onChanged: (v) => _toggle(key, v),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: palette.surface,
        middle: const Text('Notifications'),
      ),
      child: SafeArea(
        child: loading
            ? const Center(child: CupertinoActivityIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (notice.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        notice,
                        style: const TextStyle(color: ZinoPalette.coral),
                      ),
                    ),
                  _tile(palette, 'dms', 'Direct messages',
                      'New messages and forwards'),
                  _tile(palette, 'likes', 'Likes',
                      'When someone likes your post'),
                  _tile(palette, 'comments', 'Comments',
                      'When someone comments or replies'),
                  _tile(palette, 'follows', 'Follows',
                      'New followers and accepted requests'),
                ],
              ),
      ),
    );
  }
}
