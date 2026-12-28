import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../data/auth_api.dart';
import '../../data/social_api.dart';
import '../shared/widgets/user_avatar.dart';
import '../shared/widgets/verified_badge.dart';
import '../shared/theme/zino_colors.dart';

/// 3-step onboarding flow for new Zino accounts:
/// 1) Username  2) Display Name & Date of Birth  3) Find users to follow
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.api,
    required this.initialProfile,
    required this.onFinished,
    required this.onSessionExpired,
  });

  final SocialApi api;
  final UserProfile initialProfile;
  final VoidCallback onFinished;
  final VoidCallback onSessionExpired;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late final TextEditingController username;
  late final TextEditingController displayName;
  final searchController = TextEditingController();
  DateTime birthDate = DateTime(2002, 1, 1);
  int step = 0;
  bool saving = false;
  bool searching = false;
  String notice = '';
  List<UserProfile> users = [];
  final busyUsers = <String>{};
  int searchVersion = 0;
  Timer? debounce;

  @override
  void initState() {
    super.initState();
    username = TextEditingController(
      text: widget.initialProfile.username.startsWith('user_')
          ? ''
          : widget.initialProfile.username,
    );
    displayName =
        TextEditingController(text: widget.initialProfile.displayName);
  }

  @override
  void dispose() {
    debounce?.cancel();
    username.dispose();
    displayName.dispose();
    searchController.dispose();
    super.dispose();
  }

  String _dobIso() {
    final y = birthDate.year.toString().padLeft(4, '0');
    final m = birthDate.month.toString().padLeft(2, '0');
    final d = birthDate.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  void _search(String value) {
    debounce?.cancel();
    final version = ++searchVersion;
    final query = value.trim();
    setState(() {
      searching = true;
      notice = '';
    });
    if (query.isEmpty) {
      _loadPeople(query, version);
    } else {
      debounce = Timer(
          const Duration(milliseconds: 300), () => _loadPeople(query, version));
    }
  }

  Future<void> _loadPeople(String query, int version) async {
    try {
      final page = query.isEmpty
          ? await widget.api.suggestUsers()
          : await widget.api.searchUsers(query);
      if (!mounted || version != searchVersion) return;
      setState(() {
        users = page.users.where((u) => !u.isMe).toList();
        searching = false;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (!mounted || version != searchVersion) return;
      setState(() {
        searching = false;
        users = [];
        notice = 'Could not load people. Try searching again.';
      });
    }
  }

  Future<void> _toggleFollow(UserProfile user) async {
    final remove = user.isFollowing || user.followRequested;
    if (busyUsers.contains(user.userId)) return;
    setState(() {
      busyUsers.add(user.userId);
      notice = '';
    });
    try {
      if (remove) {
        await widget.api.unfollow(user.username);
      } else {
        await widget.api.follow(user.username);
      }
      if (!mounted) return;
      setState(() {
        users = [
          for (final item in users)
            if (item.userId == user.userId)
              item.copyWith(
                  isFollowing: !remove && !user.isPrivate,
                  followRequested: !remove && user.isPrivate)
            else
              item,
        ];
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) {
        setState(() => notice = 'Could not update follow status. Try again.');
      }
    } finally {
      if (mounted) setState(() => busyUsers.remove(user.userId));
    }
  }

  Future<void> _next() async {
    setState(() => notice = '');
    if (step == 0) {
      final u = username.text.trim().toLowerCase();
      if (!RegExp(r'^[a-z0-9_]{3,30}$').hasMatch(u)) {
        setState(() =>
            notice = 'Username must be 3–30 letters, numbers, or underscores.');
        return;
      }
      setState(() => step = 1);
      return;
    }
    if (step == 1) {
      if (displayName.text.trim().isEmpty) {
        setState(() => notice = 'Enter your name to continue.');
        return;
      }
      setState(() => step = 2);
      _search(searchController.text);
      return;
    }
    setState(() => saving = true);
    try {
      await widget.api.updateProfile(
        username: username.text.trim().toLowerCase(),
        displayName: displayName.text.trim(),
        birthDate: _dobIso(),
        onboarded: true,
      );
      if (mounted) widget.onFinished();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not save your profile.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: palette.surface,
        leading: step > 0
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: saving || busyUsers.isNotEmpty
                    ? null
                    : () {
                        debounce?.cancel();
                        searchVersion++;
                        setState(() {
                          notice = '';
                          step--;
                        });
                      },
                child: const Icon(LucideIcons.chevron_left,
                    color: ZinoPalette.coral),
              )
            : null,
        middle: Text('Step ${step + 1} of 3'),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  for (var i = 0; i < 3; i++)
                    Expanded(
                      child: Container(
                        height: 4,
                        margin: EdgeInsets.only(right: i < 2 ? 6 : 0),
                        decoration: BoxDecoration(
                          color: i <= step ? ZinoPalette.coral : palette.border,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 22),
              if (notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(notice,
                      style: const TextStyle(color: ZinoPalette.coral)),
                ),
              Expanded(
                child: step == 0
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Pick your username',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              color: palette.text,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'People will find and mention you with @username.',
                            style: TextStyle(color: palette.textMuted),
                          ),
                          const SizedBox(height: 18),
                          CupertinoTextField(
                            controller: username,
                            prefix: Padding(
                              padding: const EdgeInsets.only(left: 12),
                              child: Text('@',
                                  style: TextStyle(
                                      color: ZinoPalette.coral,
                                      fontWeight: FontWeight.w800)),
                            ),
                            placeholder: 'username',
                            autocorrect: false,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: palette.surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: palette.border),
                            ),
                          ),
                        ],
                      )
                    : step == 1
                        ? ListView(
                            children: [
                              Text(
                                'Tell us about you',
                                style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  color: palette.text,
                                ),
                              ),
                              const SizedBox(height: 16),
                              CupertinoTextField(
                                controller: displayName,
                                placeholder: 'Your name',
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: palette.surface,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: palette.border),
                                ),
                              ),
                              const SizedBox(height: 18),
                              Text(
                                'Date of birth',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: palette.textMuted,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Container(
                                height: 190,
                                decoration: BoxDecoration(
                                  color: palette.surface,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: palette.border),
                                ),
                                child: CupertinoDatePicker(
                                  mode: CupertinoDatePickerMode.date,
                                  initialDateTime: birthDate,
                                  minimumYear: 1930,
                                  maximumYear: DateTime.now().year - 13,
                                  onDateTimeChanged: (d) =>
                                      setState(() => birthDate = d),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Find people to follow',
                                style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  color: palette.text,
                                ),
                              ),
                              const SizedBox(height: 12),
                              CupertinoSearchTextField(
                                controller: searchController,
                                placeholder: 'Search users…',
                                enabled: !saving && busyUsers.isEmpty,
                                onChanged: _search,
                              ),
                              const SizedBox(height: 10),
                              if (searchController.text.trim().isEmpty &&
                                  users.isNotEmpty &&
                                  !searching)
                                Text('Suggested for you',
                                    style: TextStyle(color: palette.textMuted)),
                              Expanded(
                                child: searching
                                    ? const Center(
                                        child: CupertinoActivityIndicator())
                                    : users.isEmpty
                                        ? Center(
                                            child: Text(
                                                searchController.text
                                                        .trim()
                                                        .isEmpty
                                                    ? 'Search by name or find people later in Discover.'
                                                    : 'No matches. Try another name.',
                                                style: TextStyle(
                                                    color: palette.textMuted),
                                                textAlign: TextAlign.center))
                                        : ListView.separated(
                                            itemCount: users.length,
                                            separatorBuilder: (_, __) =>
                                                Container(
                                                    height: 0.6,
                                                    color: palette.border),
                                            itemBuilder: (ctx, i) {
                                              final u = users[i];
                                              final isF = u.isFollowing ||
                                                  u.followRequested;
                                              return Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        vertical: 9),
                                                child: Row(
                                                  children: [
                                                    UserAvatar(
                                                      username: u.username,
                                                      avatarUrl: u.avatarUrl,
                                                      radius: 20,
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Expanded(
                                                      child: Column(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          Row(
                                                            children: [
                                                              Flexible(
                                                                child: Text(
                                                                  u.displayName
                                                                          .isEmpty
                                                                      ? '@${u.username}'
                                                                      : u.displayName,
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style:
                                                                      TextStyle(
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w700,
                                                                    color: palette
                                                                        .text,
                                                                  ),
                                                                ),
                                                              ),
                                                              if (u
                                                                  .isVerified) ...[
                                                                const SizedBox(
                                                                    width: 4),
                                                                const VerifiedBadge(
                                                                    size: 14),
                                                              ],
                                                            ],
                                                          ),
                                                          Text(
                                                            '@${u.username}',
                                                            style: TextStyle(
                                                              fontSize: 12,
                                                              color: palette
                                                                  .textMuted,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    CupertinoButton(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 14,
                                                          vertical: 6),
                                                      minimumSize: Size.zero,
                                                      color: isF
                                                          ? palette
                                                              .surfaceSubtle
                                                          : ZinoPalette.coral,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              999),
                                                      onPressed: saving ||
                                                              busyUsers
                                                                  .contains(
                                                                      u.userId)
                                                          ? null
                                                          : () =>
                                                              _toggleFollow(u),
                                                      child: busyUsers.contains(
                                                              u.userId)
                                                          ? const CupertinoActivityIndicator(
                                                              radius: 8)
                                                          : Text(
                                                              u.followRequested
                                                                  ? 'Requested'
                                                                  : isF
                                                                      ? 'Following'
                                                                      : 'Follow',
                                                              style: TextStyle(
                                                                fontSize: 12.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                                color: isF
                                                                    ? palette
                                                                        .text
                                                                    : CupertinoColors
                                                                        .white,
                                                              ),
                                                            ),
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
              const SizedBox(height: 12),
              CupertinoButton(
                color: ZinoPalette.coral,
                borderRadius: BorderRadius.circular(14),
                onPressed: saving || busyUsers.isNotEmpty ? null : _next,
                child: saving
                    ? const CupertinoActivityIndicator(
                        color: CupertinoColors.white)
                    : Text(
                        step < 2 ? 'Continue' : 'Finish & enter Zino',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: CupertinoColors.white,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
