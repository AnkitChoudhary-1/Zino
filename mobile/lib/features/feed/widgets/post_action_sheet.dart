import 'package:cupertino_ui/cupertino_ui.dart';
import '../../../data/auth_api.dart';
import '../../../data/social_api.dart';
import 'share_sheet.dart';

enum PostAction {
  share,
  editCaption,
  postSettings,
  revokeShareLinks,
  deletePost,
  reportPost,
}

Future<void> showPostActionSheet(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
  ValueChanged<PostItem>? onPostChanged,
  ValueChanged<PostItem>? onPostDeleted,
  ValueChanged<int>? onShareCountChanged,
}) async {
  final isOwner = post.authorIsMe;
  final action = await showCupertinoModalPopup<PostAction>(
    context: context,
    builder: (ctx) => CupertinoActionSheet(
      actions: [
        CupertinoActionSheetAction(
          key: const ValueKey('post-action-share'),
          onPressed: () => Navigator.pop(ctx, PostAction.share),
          child: const Text('Share…'),
        ),
        if (isOwner) ...[
          CupertinoActionSheetAction(
            key: const ValueKey('post-action-edit'),
            onPressed: () => Navigator.pop(ctx, PostAction.editCaption),
            child: const Text('Edit caption'),
          ),
          CupertinoActionSheetAction(
            key: const ValueKey('post-action-settings'),
            onPressed: () => Navigator.pop(ctx, PostAction.postSettings),
            child: const Text('Post settings'),
          ),
          if (post.shareCount > 0)
            CupertinoActionSheetAction(
              key: const ValueKey('post-action-revoke-links'),
              onPressed: () => Navigator.pop(ctx, PostAction.revokeShareLinks),
              child: const Text('Revoke share links'),
            ),
          CupertinoActionSheetAction(
            key: const ValueKey('post-action-delete'),
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, PostAction.deletePost),
            child: const Text('Delete post'),
          ),
        ] else
          CupertinoActionSheetAction(
            key: const ValueKey('post-action-report'),
            onPressed: () => Navigator.pop(ctx, PostAction.reportPost),
            child: const Text('Report post'),
          ),
      ],
      cancelButton: CupertinoActionSheetAction(
        key: const ValueKey('post-action-cancel'),
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Cancel'),
      ),
    ),
  );
  if (!context.mounted || action == null) return;

  switch (action) {
    case PostAction.share:
      await ShareSheet.show(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
        onShareCountChanged: onShareCountChanged,
      );
    case PostAction.editCaption:
      await _editCaption(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
        onPostChanged: onPostChanged,
      );
    case PostAction.postSettings:
      await _editPostSettings(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
        onPostChanged: onPostChanged,
      );
    case PostAction.revokeShareLinks:
      await _revokeShareLinks(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
      );
    case PostAction.deletePost:
      await _deletePost(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
        onPostDeleted: onPostDeleted,
      );
    case PostAction.reportPost:
      await _reportPost(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
      );
  }
}

Future<void> _showInfo(BuildContext context, String title, String body) async {
  if (!context.mounted) return;
  await showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

Future<void> _editPostSettings(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
  ValueChanged<PostItem>? onPostChanged,
}) async {
  final updated = await Navigator.of(context, rootNavigator: true).push<PostItem>(
    CupertinoPageRoute(
      fullscreenDialog: true,
      builder: (_) => _PostSettingsScreen(
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
      ),
    ),
  );
  if (updated != null) onPostChanged?.call(updated);
}

class _PostSettingsScreen extends StatefulWidget {
  const _PostSettingsScreen({
    required this.api,
    required this.post,
    required this.onSessionExpired,
  });

  final SocialApi api;
  final PostItem post;
  final VoidCallback onSessionExpired;

  @override
  State<_PostSettingsScreen> createState() => _PostSettingsScreenState();
}

class _PostSettingsScreenState extends State<_PostSettingsScreen> {
  late final TextEditingController location =
      TextEditingController(text: widget.post.location);
  late bool commentsDisabled = widget.post.commentsDisabled;
  late bool hideLikeCount = widget.post.hideLikeCount;
  late bool sharingDisabled = widget.post.sharingDisabled;
  late String visibility = widget.post.visibility;
  bool saving = false;
  String notice = '';

  @override
  void dispose() {
    location.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving) return;
    setState(() {
      saving = true;
      notice = '';
    });
    try {
      final updated = await widget.api.updatePost(
        widget.post.id,
        commentsDisabled: commentsDisabled,
        hideLikeCount: hideLikeCount,
        sharingDisabled: sharingDisabled,
        visibility: visibility,
        location: location.text.trim(),
      );
      if (mounted) Navigator.of(context).pop(updated);
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not save settings.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget row(String title, bool value, ValueChanged<bool> onChanged) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600)),
              ),
              CupertinoSwitch(
                value: value,
                activeTrackColor: const Color(0xFFDC3054),
                onChanged: saving ? null : onChanged,
              ),
            ],
          ),
        );

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('Post settings'),
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: saving ? null : _save,
          child: saving
              ? const CupertinoActivityIndicator()
              : const Text(
                  'Save',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFDC3054),
                  ),
                ),
        ),
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(notice,
                    style: const TextStyle(color: Color(0xFFDC3054))),
              ),
            const Text('Audience',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            CupertinoSlidingSegmentedControl<String>(
              groupValue: visibility,
              onValueChanged: (v) {
                if (v != null && !saving) setState(() => visibility = v);
              },
              children: const {
                'default': Text('Everyone'),
                'followers': Text('Followers'),
                'only_me': Text('Only me'),
              },
            ),
            const SizedBox(height: 16),
            const Text('Location',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            CupertinoTextField(
              controller: location,
              placeholder: 'Add location',
              maxLength: 120,
              padding: const EdgeInsets.all(12),
            ),
            const SizedBox(height: 16),
            row('Turn off commenting', commentsDisabled,
                (v) => setState(() => commentsDisabled = v)),
            row('Hide like count', hideLikeCount,
                (v) => setState(() => hideLikeCount = v)),
            row('Disable sharing', sharingDisabled,
                (v) => setState(() => sharingDisabled = v)),
          ],
        ),
      ),
    );
  }
}

Future<void> _editCaption(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
  ValueChanged<PostItem>? onPostChanged,
}) async {
  final caption = await Navigator.of(context).push<String>(
    CupertinoPageRoute(
      builder: (_) => PostTextEditorScreen(initial: post.caption),
    ),
  );
  if (caption == null || !context.mounted) return;
  try {
    final updated = await api.updateCaption(post.id, caption);
    onPostChanged?.call(updated);
  } on SessionExpired {
    if (context.mounted) onSessionExpired();
  } on AuthException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not update', e.message);
  } on SocialException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not update', e.message);
  } catch (_) {
    if (context.mounted) {
      await _showInfo(context, 'Could not update', 'Please try again.');
    }
  }
}

Future<void> _deletePost(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
  ValueChanged<PostItem>? onPostDeleted,
}) async {
  final confirmed = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Delete post?'),
      content: const Text('This can’t be undone.'),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await api.deletePost(post.id);
    onPostDeleted?.call(post);
  } on SessionExpired {
    if (context.mounted) onSessionExpired();
  } on AuthException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not delete', e.message);
  } on SocialException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not delete', e.message);
  } catch (_) {
    if (context.mounted) {
      await _showInfo(context, 'Could not delete', 'Please try again.');
    }
  }
}

Future<void> _revokeShareLinks(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
}) async {
  final confirmed = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Revoke all share links?'),
      content:
          const Text('Existing public links for this post will stop working.'),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Revoke'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await api.revokeShareLinks(post.id);
    if (context.mounted) {
      await _showInfo(
        context,
        'Share links revoked',
        'Previous share links for this post are no longer active.',
      );
    }
  } on SessionExpired {
    if (context.mounted) onSessionExpired();
  } on AuthException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not revoke', e.message);
  } on SocialException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not revoke', e.message);
  } catch (_) {
    if (context.mounted) {
      await _showInfo(context, 'Could not revoke', 'Please try again.');
    }
  }
}

Future<void> _reportPost(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
}) async {
  final reason = await Navigator.of(context).push<String>(
    CupertinoPageRoute(
      builder: (_) => const PostTextEditorScreen(initial: '', report: true),
    ),
  );
  if (reason == null || !context.mounted) return;
  try {
    await api.report(targetType: 'post', targetId: post.id, reason: reason);
    if (context.mounted) {
      await _showInfo(context, 'Report submitted', 'Thanks for letting us know.');
    }
  } on SessionExpired {
    if (context.mounted) onSessionExpired();
  } on AuthException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not report', e.message);
  } on SocialException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not report', e.message);
  } catch (_) {
    if (context.mounted) {
      await _showInfo(context, 'Could not report', 'Please try again.');
    }
  }
}

class PostTextEditorScreen extends StatefulWidget {
  const PostTextEditorScreen({
    super.key,
    required this.initial,
    this.report = false,
  });

  final String initial;
  final bool report;

  @override
  State<PostTextEditorScreen> createState() => _PostTextEditorScreenState();
}

class _PostTextEditorScreenState extends State<PostTextEditorScreen> {
  late final TextEditingController controller =
      TextEditingController(text: widget.initial);
  String notice = '';

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
        navigationBar: CupertinoNavigationBar(
          middle: Text(widget.report ? 'Report post' : 'Edit caption'),
        ),
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              CupertinoTextField(
                key: const ValueKey('edit-caption'),
                controller: controller,
                minLines: 4,
                maxLines: 10,
                maxLength: widget.report ? 500 : 2200,
                placeholder:
                    widget.report ? 'Reason for report' : 'Write a caption',
                padding: const EdgeInsets.all(14),
              ),
              if (notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(notice),
                ),
              const SizedBox(height: 12),
              CupertinoButton.filled(
                key: const ValueKey('submit-post-text'),
                onPressed: () {
                  final text = controller.text.trim();
                  if (widget.report && text.isEmpty) {
                    setState(() => notice = 'Enter a reason.');
                    return;
                  }
                  Navigator.pop(context, text);
                },
                child: Text(widget.report ? 'Submit' : 'Save caption'),
              ),
            ],
          ),
        ),
      );
}
