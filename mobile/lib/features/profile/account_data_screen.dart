import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/auth_api.dart';
import '../../data/social_api.dart';
import '../shared/theme/zino_colors.dart';

class AccountDataScreen extends StatefulWidget {
  const AccountDataScreen({
    super.key,
    required this.api,
    required this.username,
    required this.onSignedOut,
  });

  final SocialApi api;
  final String username;
  final VoidCallback onSignedOut;

  @override
  State<AccountDataScreen> createState() => _AccountDataScreenState();
}

class _AccountDataScreenState extends State<AccountDataScreen> {
  final password = TextEditingController();
  bool busy = false;
  String notice = '';

  @override
  void dispose() {
    password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      await action();
    } on SessionExpired {
      if (mounted) widget.onSignedOut();
    } on AuthException catch (e) {
      notice = e.message;
    } on SocialException catch (e) {
      notice = e.message;
    } catch (_) {
      notice =
          'Could not complete the request. Check your connection and try again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _export() async {
    final bytes = await widget.api.exportAccount();
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox;
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'application/json')],
      fileNameOverrides: const ['zino-export.json'],
      sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
    ));
  }

  Future<void> _confirmDeletion() async {
    if (password.text.isEmpty) {
      setState(() => notice = 'Enter your current password to continue.');
      return;
    }
    FocusScope.of(context).unfocus();
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('Delete @${widget.username}?'),
        content: const Text(
            'Your account, posts and messages will be permanently deleted. This cannot be undone.'),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Permanently delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final value = password.text;
    password.clear();
    await _run(() async {
      await widget.api.deleteAccount(value);
      if (mounted) widget.onSignedOut();
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final heading = TextStyle(
        color: palette.text, fontSize: 19, fontWeight: FontWeight.w700);
    final detail =
        TextStyle(color: palette.textMuted, fontSize: 15, height: 1.4);
    return PopScope(
      canPop: !busy,
      child: CupertinoPageScaffold(
        backgroundColor: palette.phoneBg,
        navigationBar:
            const CupertinoNavigationBar(middle: Text('Account and data')),
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('Get a copy of your data', style: heading),
              const SizedBox(height: 8),
              Text(
                  'Save your profile, posts, messages and activity as JSON. Photos and videos are excluded. This file contains private data. Choose a trusted destination.',
                  style: detail),
              const SizedBox(height: 14),
              CupertinoButton.filled(
                onPressed: busy ? null : () => _run(_export),
                child: const Text('Export my data'),
              ),
              const SizedBox(height: 32),
              Text('Delete account', style: heading),
              const SizedBox(height: 8),
              Text(
                  'Deleting @${widget.username} is permanent and signs you out on every device. Export your data first if you want to keep a copy.',
                  style: detail),
              const SizedBox(height: 14),
              CupertinoTextField(
                controller: password,
                enabled: !busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                placeholder: 'Current password',
                padding: const EdgeInsets.all(14),
              ),
              CupertinoButton(
                onPressed: busy ? null : _confirmDeletion,
                child: const Text('Delete my account',
                    style: TextStyle(color: CupertinoColors.systemRed)),
              ),
              if (busy) const CupertinoActivityIndicator(),
              if (notice.isNotEmpty)
                Semantics(
                    liveRegion: true,
                    child: Text(notice,
                        style: const TextStyle(color: ZinoPalette.coral))),
            ],
          ),
        ),
      ),
    );
  }
}
