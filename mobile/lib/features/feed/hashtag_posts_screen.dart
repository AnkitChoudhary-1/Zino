import 'package:cupertino_ui/cupertino_ui.dart';
import '../../data/auth_api.dart';
import '../../data/social_api.dart';
import 'comments_screen.dart';
import 'widgets/post_card.dart';
import '../profile/profile_screen.dart';
import '../shared/theme/zino_colors.dart';

/// Shows all visible posts tagged with `#tag`.
class HashtagPostsScreen extends StatefulWidget {
  const HashtagPostsScreen({
    super.key,
    required this.api,
    required this.tag,
    required this.onSessionExpired,
  });

  final SocialApi api;
  final String tag;
  final VoidCallback onSessionExpired;

  static Future<void> show(
    BuildContext context, {
    required SocialApi api,
    required String tag,
    required VoidCallback onSessionExpired,
  }) {
    return Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => HashtagPostsScreen(
          api: api,
          tag: tag,
          onSessionExpired: onSessionExpired,
        ),
      ),
    );
  }

  @override
  State<HashtagPostsScreen> createState() => _HashtagPostsScreenState();
}

class _HashtagPostsScreenState extends State<HashtagPostsScreen> {
  List<PostItem> posts = [];
  bool loading = true;
  String notice = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      notice = '';
    });
    try {
      final page = await widget.api.exploreByTag(widget.tag);
      if (!mounted) return;
      setState(() {
        posts = page.posts;
        loading = false;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          notice = 'Could not load posts for #${widget.tag}.';
        });
      }
    }
  }

  Future<void> _toggleLike(PostItem post) async {
    final idx = posts.indexWhere((p) => p.id == post.id);
    if (idx < 0) return;
    final liked = !post.liked;
    setState(() {
      posts[idx] = post.copyWith(
        liked: liked,
        likeCount: (post.likeCount + (liked ? 1 : -1)).clamp(0, 1 << 30),
      );
    });
    try {
      if (liked) {
        await widget.api.likePost(post.id);
      } else {
        await widget.api.unlikePost(post.id);
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) {
        final i = posts.indexWhere((p) => p.id == post.id);
        if (i >= 0) setState(() => posts[i] = post);
      }
    }
  }

  Future<void> _toggleBookmark(PostItem post) async {
    final idx = posts.indexWhere((p) => p.id == post.id);
    if (idx < 0) return;
    final saved = !post.bookmarked;
    setState(() => posts[idx] = post.copyWith(bookmarked: saved));
    try {
      if (saved) {
        await widget.api.bookmarkPost(post.id);
      } else {
        await widget.api.unbookmarkPost(post.id);
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) {
        final i = posts.indexWhere((p) => p.id == post.id);
        if (i >= 0) setState(() => posts[i] = post);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: palette.surface,
        middle: Text(
          '#${widget.tag}',
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            color: ZinoPalette.coral,
          ),
        ),
      ),
      child: SafeArea(
        child: loading
            ? const Center(child: CupertinoActivityIndicator())
            : notice.isNotEmpty
                ? Center(
                    child: Text(notice,
                        style: const TextStyle(color: ZinoPalette.coral)))
                : posts.isEmpty
                    ? Center(
                        child: Text(
                          'No posts with #${widget.tag} yet.',
                          style: TextStyle(color: palette.textMuted),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: posts.length,
                        itemBuilder: (ctx, i) {
                          final post = posts[i];
                          return PostCard(
                            api: widget.api,
                            post: post,
                            allowFullScreenImage: true,
                            onSessionExpired: widget.onSessionExpired,
                            onToggleLike: _toggleLike,
                            onToggleBookmark: _toggleBookmark,
                            onOpenProfile: (username) =>
                                Navigator.of(context).push(
                              CupertinoPageRoute(
                                builder: (_) => ProfileScreen(
                                  api: widget.api,
                                  username: username,
                                  onSessionExpired: widget.onSessionExpired,
                                ),
                              ),
                            ),
                            onOpenComments: (p) => CommentsScreen.show(
                              context,
                              api: widget.api,
                              post: p,
                              onSessionExpired: widget.onSessionExpired,
                            ),
                          );
                        },
                      ),
      ),
    );
  }
}
