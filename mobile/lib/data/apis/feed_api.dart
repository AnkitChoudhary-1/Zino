import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import '../api_transport.dart';
import '../models/social_models.dart';
import '../outbox.dart';

class FeedApi {
  static const int _maxCachedImages = 48;
  static const int _maxCachedImageBytes = 32 * 1024 * 1024;

  FeedApi(this.transport);

  final ApiTransport transport;
  final LinkedHashMap<String, Uint8List> _imageCache =
      LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List>> _imageInFlight = {};
  int _cachedImageBytes = 0;

  Uint8List? cachedPostImage(String id) {
    final existing = _imageCache.remove(id);
    if (existing != null) {
      _imageCache[id] = existing;
    }
    return existing;
  }

  void evictPostImage(String id) {
    final removed = _imageCache.remove(id);
    if (removed != null) _cachedImageBytes -= removed.lengthInBytes;
  }

  void clearImageCache() {
    _imageCache.clear();
    _imageInFlight.clear();
    _cachedImageBytes = 0;
  }

  void _storePostImage(String id, Uint8List bytes) {
    evictPostImage(id);
    if (bytes.lengthInBytes > _maxCachedImageBytes) return;
    _imageCache[id] = bytes;
    _cachedImageBytes += bytes.lengthInBytes;
    while (_imageCache.length > _maxCachedImages ||
        _cachedImageBytes > _maxCachedImageBytes) {
      final oldestKey = _imageCache.keys.first;
      final removed = _imageCache.remove(oldestKey);
      if (removed != null) _cachedImageBytes -= removed.lengthInBytes;
    }
  }

  Future<int> likeComment(String commentId) async {
    final response = await transport.auth.authorizedRequest(
        'PUT', '/v1/comments/${Uri.encodeComponent(commentId)}/like');
    return (transport.expect(response, 200)['like_count'] as num?)?.toInt() ?? 0;
  }

  Future<int> unlikeComment(String commentId) async {
    final response = await transport.auth.authorizedRequest(
        'DELETE', '/v1/comments/${Uri.encodeComponent(commentId)}/like');
    return (transport.expect(response, 200)['like_count'] as num?)?.toInt() ?? 0;
  }

  Future<PostPage> feed({String? cursor}) => _posts('/v1/feed', cursor: cursor);

  Future<PostPage> explore({String? cursor}) =>
      _posts('/v1/explore', cursor: cursor);

  Future<PostPage> userPosts(String username, {String? cursor}) =>
      _posts('/v1/profiles/${Uri.encodeComponent(username.trim())}/posts',
          cursor: cursor);

  Future<PostPage> _posts(String path, {String? cursor}) async {
    final uri = Uri(
        path: path,
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await transport.auth.authorizedRequest('GET', uri.toString());
    return PostPage.fromJson(transport.expect(response, 200));
  }

  Future<PostItem> createPost({
    required List<int> imageBytes,
    required String filename,
    required String caption,
  }) async {
    final response = await transport.auth.authorizedMultipart('/v1/posts',
        fields: {'caption': caption},
        fileField: 'image',
        fileBytes: imageBytes,
        filename: filename);
    return PostItem.fromJson(transport.expect(response, 201));
  }

  Future<PostItem?> createPostMultiple({
    Outbox? outbox,
    required List<({List<int> bytes, String filename})> images,
    required String caption,
    bool commentsDisabled = false,
    bool hideLikeCount = false,
    bool sharingDisabled = false,
    String visibility = 'default',
    String aspectMode = 'original',
    String location = '',
    DateTime? publishedAt,
    List<String>? altTexts,
    void Function(int sent, int total)? onProgress,
  }) async {
    final fields = <String, String>{
      'caption': caption,
      if (commentsDisabled) 'comments_disabled': 'true',
      if (hideLikeCount) 'hide_like_count': 'true',
      if (sharingDisabled) 'sharing_disabled': 'true',
      if (visibility != 'default') 'visibility': visibility,
      if (aspectMode != 'original') 'aspect_mode': aspectMode,
      if (location.trim().isNotEmpty) 'location': location.trim(),
      if (publishedAt != null) 'published_at': publishedAt.toUtc().toIso8601String(),
      if (altTexts != null && altTexts.any((e) => e.trim().isNotEmpty))
        'alt_texts': jsonEncode(altTexts),
    };
    if (outbox != null && outbox.enabled) {
      await outbox.enqueue(DeliveryKind.post, fields, files: images);
      return null;
    }
    if (images.length == 1 &&
        onProgress == null &&
        !commentsDisabled &&
        !hideLikeCount &&
        !sharingDisabled &&
        visibility == 'default' &&
        aspectMode == 'original' &&
        location.trim().isEmpty &&
        publishedAt == null &&
        (altTexts == null || altTexts.every((e) => e.trim().isEmpty))) {
      return createPost(
        imageBytes: images.first.bytes,
        filename: images.first.filename,
        caption: caption,
      );
    }
    final response = await transport.auth.authorizedMultipartMany(
      '/v1/posts',
      fields: fields,
      fileField: images.length == 1 ? 'image' : 'images',
      files: images,
      onProgress: onProgress,
    );
    return PostItem.fromJson(transport.expect(response, 201));
  }

  Future<PostItem> updatePost(
    String id, {
    String? caption,
    bool? commentsDisabled,
    bool? hideLikeCount,
    bool? sharingDisabled,
    String? visibility,
    String? location,
  }) async {
    final body = <String, dynamic>{
      if (caption != null) 'caption': caption,
      if (commentsDisabled != null) 'comments_disabled': commentsDisabled,
      if (hideLikeCount != null) 'hide_like_count': hideLikeCount,
      if (sharingDisabled != null) 'sharing_disabled': sharingDisabled,
      if (visibility != null) 'visibility': visibility,
      if (location != null) 'location': location,
    };
    final response = await transport.auth.authorizedRequest(
      'PATCH',
      '/v1/posts/${Uri.encodeComponent(id)}',
      bodyBytes: utf8.encode(jsonEncode(body)),
    );
    return PostItem.fromJson(transport.expect(response, 200));
  }

  Future<void> deletePost(String id) async {
    final response = await transport.auth.authorizedRequest(
        'DELETE', '/v1/posts/${Uri.encodeComponent(id)}');
    transport.expect(response, 204);
    evictPostImage(id);
  }

  Future<PostItem> post(String id) async {
    final response = await transport.auth.authorizedRequest('GET', '/v1/posts/${Uri.encodeComponent(id)}');
    return PostItem.fromJson(transport.expect(response, 200));
  }

  Future<PostItem> updateCaption(String id, String caption) async {
    final response = await transport.auth.authorizedRequest('PATCH', '/v1/posts/${Uri.encodeComponent(id)}',
      bodyBytes: utf8.encode(jsonEncode({'caption': caption})));
    return PostItem.fromJson(transport.expect(response, 200));
  }

  Uint8List? cachedPostMedia(String id, int index) =>
      index == 0 ? cachedPostImage(id) : cachedPostImage('$id#$index');

  Future<Uint8List> postMediaBytes(String id, int index) {
    if (index == 0) return postImage(id);
    final cacheKey = '$id#$index';
    final cached = cachedPostImage(cacheKey);
    if (cached != null) return Future.value(cached);
    final pending = _imageInFlight[cacheKey];
    if (pending != null) return pending;
    final future = () async {
      final response = await transport.auth.authorizedRequest(
          'GET', '/v1/posts/${Uri.encodeComponent(id)}/media/$index');
      if (response.statusCode != 200) {
        throw SocialException(transport.errorMessage(response));
      }
      final bytes = response.bodyBytes;
      _storePostImage(cacheKey, bytes);
      return bytes;
    }();
    _imageInFlight[cacheKey] = future;
    return future.whenComplete(() {
      if (identical(_imageInFlight[cacheKey], future)) {
        _imageInFlight.remove(cacheKey);
      }
    });
  }

  Future<Uint8List> postImage(String id) {
    final cached = cachedPostImage(id);
    if (cached != null) return Future.value(cached);
    final pending = _imageInFlight[id];
    if (pending != null) return pending;
    final future = () async {
      final response = await transport.auth.authorizedRequest(
          'GET', '/v1/posts/${Uri.encodeComponent(id)}/image');
      if (response.statusCode != 200) {
        throw SocialException(transport.errorMessage(response));
      }
      final bytes = response.bodyBytes;
      _storePostImage(id, bytes);
      return bytes;
    }();
    _imageInFlight[id] = future;
    return future.whenComplete(() {
      if (identical(_imageInFlight[id], future)) _imageInFlight.remove(id);
    });
  }

  Future<UserSearchPage> postLikes(String id, {String? cursor}) async {
    final uri = Uri(
      path: '/v1/posts/${Uri.encodeComponent(id)}/likes',
      queryParameters: cursor == null ? null : {'cursor': cursor},
    );
    final response =
        await transport.auth.authorizedRequest('GET', uri.toString());
    return UserSearchPage.fromJson(transport.expect(response, 200));
  }

  Future<void> likePost(String id) async {
    final response = await transport.auth.authorizedRequest(
        'POST', '/v1/posts/${Uri.encodeComponent(id)}/like');
    transport.expect(response, 204);
  }

  Future<void> unlikePost(String id) async {
    final response = await transport.auth.authorizedRequest(
        'DELETE', '/v1/posts/${Uri.encodeComponent(id)}/like');
    transport.expect(response, 204);
  }

  Future<CommentPage> comments(String postId, {String? cursor}) async {
    final uri = Uri(
        path: '/v1/posts/${Uri.encodeComponent(postId)}/comments',
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await transport.auth.authorizedRequest('GET', uri.toString());
    return CommentPage.fromJson(transport.expect(response, 200));
  }

  Future<CommentItem> addComment(
    String postId,
    String body, {
    String? parentId,
  }) async {
    final payload = <String, dynamic>{
      'body': body,
      if (parentId != null && parentId.isNotEmpty) 'parent_id': parentId,
    };
    final response = await transport.auth.authorizedRequest(
        'POST', '/v1/posts/${Uri.encodeComponent(postId)}/comments',
        bodyBytes: utf8.encode(jsonEncode(payload)));
    return CommentItem.fromJson(transport.expect(response, 201));
  }

  Future<PostPage> exploreByTag(String tag, {String? cursor}) {
    final clean = tag.trim().replaceFirst(RegExp(r'^#+'), '');
    return _posts('/v1/explore?tag=${Uri.encodeQueryComponent(clean)}',
        cursor: cursor);
  }

  Future<void> deleteComment(String id) async {
    final response = await transport.auth.authorizedRequest(
        'DELETE', '/v1/comments/${Uri.encodeComponent(id)}');
    transport.expect(response, 204);
  }

  Future<void> bookmarkPost(String id) async {
    final response = await transport.auth.authorizedRequest(
        'POST', '/v1/posts/${Uri.encodeComponent(id)}/bookmark');
    transport.expect(response, 204);
  }

  Future<void> unbookmarkPost(String id) async {
    final response = await transport.auth.authorizedRequest(
        'DELETE', '/v1/posts/${Uri.encodeComponent(id)}/bookmark');
    transport.expect(response, 204);
  }

  Future<ShareResult> sharePost(
    String id, {
    String channel = 'external',
    String? recipientUsername,
  }) async {
    final body = <String, dynamic>{
      'channel': channel,
      if (recipientUsername != null && recipientUsername.trim().isNotEmpty)
        'recipient_username': recipientUsername.trim(),
    };
    final response = await transport.auth.authorizedRequest(
      'POST',
      '/v1/posts/${Uri.encodeComponent(id)}/share',
      bodyBytes: utf8.encode(jsonEncode(body)),
    );
    return ShareResult.fromJson(transport.expect(response, 200));
  }

  Future<void> revokeShareLinks(String id) async {
    final response = await transport.auth.authorizedRequest(
      'DELETE',
      '/v1/posts/${Uri.encodeComponent(id)}/share-links',
    );
    transport.expect(response, 204);
  }

  Future<PostPage> bookmarks({String? cursor}) =>
      _posts('/v1/bookmarks', cursor: cursor);

}
