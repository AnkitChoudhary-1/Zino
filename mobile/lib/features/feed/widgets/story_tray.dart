import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../data/social_api.dart';
import '../../shared/widgets/user_avatar.dart';
import '../../shared/theme/zino_colors.dart';

class StoryTray extends StatelessWidget {
  const StoryTray({
    super.key,
    required this.groups,
    required this.onTapAdd,
    required this.onTapGroup,
    this.myUsername = '',
    this.myAvatarUrl = '',
  });

  final List<StoryGroup> groups;
  final VoidCallback onTapAdd;
  final void Function(int index) onTapGroup;
  final String myUsername;
  final String myAvatarUrl;

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final selfIndex = groups.indexWhere((g) => g.isSelf);
    final hasSelf = selfIndex >= 0;

    return Container(
      height: 102,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: palette.border, width: 0.5),
        ),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        itemCount: hasSelf ? groups.length : groups.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          if (!hasSelf && index == 0) {
            return _StoryTile(
              label: 'Your story',
              username: myUsername.isEmpty ? 'You' : myUsername,
              avatarUrl: myAvatarUrl,
              hasRing: false,
              unseen: false,
              showAddBadge: true,
              onTap: onTapAdd,
              onTapAdd: onTapAdd,
              textColor: palette.textMuted,
              bgColor: palette.phoneBg,
            );
          }
          final groupIdx = hasSelf ? index : index - 1;
          final g = groups[groupIdx];
          final label = g.isSelf
              ? 'Your story'
              : (g.displayName.isNotEmpty ? g.displayName : g.username);
          return _StoryTile(
            label: label,
            username: g.username,
            avatarUrl: g.avatarUrl,
            hasRing: true,
            unseen: g.isSelf ? false : g.hasUnseen,
            showAddBadge: g.isSelf,
            onTap: () => onTapGroup(groupIdx),
            onTapAdd: g.isSelf ? onTapAdd : null,
            textColor: (g.hasUnseen && !g.isSelf)
                ? palette.text
                : palette.textMuted,
            bgColor: palette.phoneBg,
          );
        },
      ),
    );
  }
}

class _StoryTile extends StatelessWidget {
  const _StoryTile({
    required this.label,
    required this.username,
    required this.avatarUrl,
    required this.hasRing,
    required this.unseen,
    required this.showAddBadge,
    required this.onTap,
    required this.textColor,
    required this.bgColor,
    this.onTapAdd,
  });

  final String label;
  final String username;
  final String avatarUrl;
  final bool hasRing;
  final bool unseen;
  final bool showAddBadge;
  final VoidCallback onTap;
  final VoidCallback? onTapAdd;
  final Color textColor;
  final Color bgColor;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 66,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 60,
                  height: 60,
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: hasRing && unseen
                        ? const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              ZinoPalette.coral,
                              Color(0xFFFF6B8B),
                              Color(0xFFFFB830),
                            ],
                          )
                        : null,
                    border: hasRing && !unseen
                        ? Border.all(
                            color: CupertinoColors.systemGrey3
                                .resolveFrom(context),
                            width: 1.8,
                          )
                        : (!hasRing
                            ? Border.all(
                                color: CupertinoColors.systemGrey4
                                    .resolveFrom(context),
                                width: 1.2,
                              )
                            : null),
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: bgColor,
                    ),
                    child: UserAvatar(
                      username: username,
                      avatarUrl: avatarUrl,
                      radius: 25,
                    ),
                  ),
                ),
                if (showAddBadge)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: GestureDetector(
                      onTap: onTapAdd ?? onTap,
                      child: Container(
                        width: 21,
                        height: 21,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: ZinoPalette.coral,
                          shape: BoxShape.circle,
                          border: Border.all(color: bgColor, width: 2),
                        ),
                        child: const Icon(
                          LucideIcons.plus,
                          color: CupertinoColors.white,
                          size: 12,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: unseen ? FontWeight.w700 : FontWeight.w500,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
