import 'package:cupertino_ui/cupertino_ui.dart';
import '../../../data/outbox.dart';
import '../theme/zino_colors.dart';

class OutboxPanel extends StatelessWidget {
  const OutboxPanel(
      {super.key, required this.outbox, this.conversation, this.inbox = false});
  final Outbox outbox;
  final String? conversation;
  final bool inbox;

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    return ListenableBuilder(
        listenable: outbox,
        builder: (context, _) {
          final items = outbox.items
              .where((item) => inbox
                  ? item.conversation.isNotEmpty
                  : item.conversation == (conversation ?? ''))
              .toList();
          if (items.isEmpty) return const SizedBox.shrink();
          return Container(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .18),
            color: palette.surfaceSubtle,
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                final progress = item.progress;
                final title = switch (item.kind) {
                  DeliveryKind.text => item.fields['body'] ?? 'Message',
                  DeliveryKind.media =>
                    item.fields['caption'] ?? 'Media message',
                  DeliveryKind.post => item.files.length == 1
                      ? 'Post'
                      : 'Post · ${item.files.length} files',
                  DeliveryKind.story => 'Story',
                };
                final waiting = item.retryAt != null || item.failure != null;
                final status = progress != null
                    ? item.files.isEmpty
                        ? 'Sending…'
                        : progress >= 1
                            ? 'Processing…'
                            : 'Uploading ${(100 * progress).round()}%'
                    : item.failure ?? (waiting ? 'Waiting to retry' : 'Queued');
                final blocked =
                    items.take(index).any((other) => other.lane == item.lane);
                return Padding(
                  key: ValueKey(item.id),
                  padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                  child: Row(children: [
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: palette.text)),
                          Text(status,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: item.failure == null
                                      ? palette.textMuted
                                      : ZinoPalette.coral)),
                        ])),
                    if (progress == null && waiting && !blocked)
                      CupertinoButton(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          onPressed: () => outbox.retry(item),
                          child: const Text('Retry')),
                    if (progress == null)
                      CupertinoButton(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          onPressed: () async {
                            final yes = await showCupertinoDialog<bool>(
                                context: context,
                                builder: (ctx) => CupertinoAlertDialog(
                                      title: const Text('Remove from outbox?'),
                                      content: const Text(
                                          'This stops future attempts. It cannot recall an item already delivered.'),
                                      actions: [
                                        CupertinoDialogAction(
                                            onPressed: () =>
                                                Navigator.pop(ctx, false),
                                            child: const Text('Keep')),
                                        CupertinoDialogAction(
                                            isDestructiveAction: true,
                                            onPressed: () =>
                                                Navigator.pop(ctx, true),
                                            child: const Text('Remove')),
                                      ],
                                    ));
                            if (yes == true) await outbox.discard(item);
                          },
                          child: Icon(CupertinoIcons.xmark_circle,
                              color: palette.textMuted,
                              semanticLabel: 'Remove from outbox')),
                  ]),
                );
              },
            ),
          );
        });
  }
}
