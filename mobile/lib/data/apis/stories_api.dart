import 'dart:convert';

import '../api_transport.dart';
import '../models/social_models.dart';

class StoriesApi {
  const StoriesApi(this.transport);

  final ApiTransport transport;

  Future<List<StoryGroup>> storyTray() async {
    final response = await transport.auth.authorizedRequest('GET', '/v1/stories/tray');
    final data = transport.expect(response, 200);
    final raw = data['groups'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(StoryGroup.fromJson)
        .toList();
  }

  Future<List<StoryItem>> userStories(String userId) async {
    final response = await transport.auth.authorizedRequest(
      'GET',
      '/v1/users/${Uri.encodeComponent(userId)}/stories',
    );
    final data = transport.expect(response, 200);
    final raw = data['stories'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(StoryItem.fromJson)
        .toList();
  }

  Future<StoryItem> createStory({
    required List<int> bytes,
    required String filename,
    String caption = '',
    void Function(int sent, int total)? onProgress,
  }) async {
    final response = await transport.auth.authorizedMultipartMany(
      '/v1/stories',
      fields: {
        if (caption.trim().isNotEmpty) 'caption': caption.trim(),
      },
      fileField: 'media',
      files: [(bytes: bytes, filename: filename)],
      onProgress: onProgress,
    );
    return StoryItem.fromJson(transport.expect(response, 201));
  }

  Future<void> markStoryViewed(String storyId) async {
    final response = await transport.auth.authorizedRequest(
      'POST',
      '/v1/stories/${Uri.encodeComponent(storyId)}/view',
    );
    transport.expect(response, 204);
  }

  Future<void> reactToStory(String storyId, String emoji) async {
    final response = await transport.auth.authorizedRequest(
      'POST',
      '/v1/stories/${Uri.encodeComponent(storyId)}/react',
      bodyBytes: utf8.encode(jsonEncode({'emoji': emoji})),
    );
    transport.expect(response, 204);
  }

  Future<void> removeStoryReaction(String storyId) async {
    final response = await transport.auth.authorizedRequest(
      'DELETE',
      '/v1/stories/${Uri.encodeComponent(storyId)}/react',
    );
    transport.expect(response, 204);
  }

  Future<List<StoryViewer>> storyViewers(String storyId) async {
    final response = await transport.auth.authorizedRequest(
      'GET',
      '/v1/stories/${Uri.encodeComponent(storyId)}/viewers',
    );
    final data = transport.expect(response, 200);
    final raw = data['viewers'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(StoryViewer.fromJson)
        .toList();
  }

  Future<void> deleteStory(String storyId) async {
    final response = await transport.auth.authorizedRequest(
      'DELETE',
      '/v1/stories/${Uri.encodeComponent(storyId)}',
    );
    transport.expect(response, 204);
  }

}
