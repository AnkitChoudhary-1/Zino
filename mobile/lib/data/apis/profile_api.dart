import 'dart:convert';
import 'dart:typed_data';

import '../api_transport.dart';
import '../models/social_models.dart';

class ProfileApi {
  const ProfileApi(this.transport);

  final ApiTransport transport;

  Future<Uint8List> exportAccount() async {
    final response = await transport.auth.authorizedRequest(
        'GET', '/v1/me/export',
        timeout: const Duration(minutes: 1));
    final data = transport.expect(response, 200);
    if (data['profile'] is! Map || data['exported_at'] is! String) {
      throw const SocialException('The account export was incomplete.');
    }
    return response.bodyBytes;
  }

  Future<void> deleteAccount(String password) async {
    final response = await transport.auth.authorizedRequest('DELETE', '/v1/me',
        bodyBytes: utf8.encode(jsonEncode({'password': password})),
        timeout: const Duration(minutes: 1));
    if (response.statusCode == 401) {
      throw const SocialException('Incorrect password. Please try again.');
    }
    transport.expect(response, 204);
  }

  Future<UserSearchPage> suggestUsers() async {
    final response =
        await transport.auth.authorizedRequest('GET', '/v1/suggestions/users');
    // Older deployments still support manual search during the rollout.
    if (response.statusCode == 404) return const UserSearchPage(users: []);
    return UserSearchPage.fromJson(transport.expect(response, 200));
  }

  Future<UserProfile> me() async {
    final response = await transport.auth.authorizedRequest('GET', '/v1/me');
    return UserProfile.fromJson(transport.expect(response, 200));
  }

  Future<UserProfile> profile(String username) async {
    final response = await transport.auth.authorizedRequest(
        'GET', '/v1/profiles/${Uri.encodeComponent(username.trim())}');
    return UserProfile.fromJson(transport.expect(response, 200));
  }

  Future<UserProfile> updateProfile({
    String? username,
    String? displayName,
    String? bio,
    bool? isPrivate,
    bool? showActiveStatus,
    String? birthDate,
    bool? onboarded,
  }) async {
    final body = <String, dynamic>{
      if (username != null) 'username': username,
      if (displayName != null) 'display_name': displayName,
      if (bio != null) 'bio': bio,
      if (isPrivate != null) 'is_private': isPrivate,
      if (showActiveStatus != null) 'show_active_status': showActiveStatus,
      if (birthDate != null) 'birth_date': birthDate,
      if (onboarded != null) 'onboarded': onboarded,
    };
    final response = await transport.auth.authorizedRequest('PATCH', '/v1/me',
        bodyBytes: utf8.encode(jsonEncode(body)));
    return UserProfile.fromJson(transport.expect(response, 200));
  }

  Future<void> follow(String username) async {
    final response = await transport.auth.authorizedRequest(
        'POST', '/v1/profiles/${Uri.encodeComponent(username.trim())}/follow');
    transport.expect(response, 204);
  }

  Future<void> unfollow(String username) async {
    final response = await transport.auth.authorizedRequest('DELETE',
        '/v1/profiles/${Uri.encodeComponent(username.trim())}/follow');
    transport.expect(response, 204);
  }

  Future<UserSearchPage> followRequests({String? cursor}) =>
      _followList('/v1/follow-requests', cursor: cursor);

  Future<void> respondFollowRequest(String id, {required bool accept}) async {
    final response = await transport.auth.authorizedRequest(
        accept ? 'POST' : 'DELETE',
        '/v1/follow-requests/${Uri.encodeComponent(id)}');
    transport.expect(response, 204);
  }

  Future<UserSearchPage> searchUsers(String query, {String? cursor}) async {
    final uri = Uri(
        path: '/v1/search/users',
        queryParameters: {'q': query, if (cursor != null) 'cursor': cursor});
    final response =
        await transport.auth.authorizedRequest('GET', uri.toString());
    return UserSearchPage.fromJson(transport.expect(response, 200));
  }

  Future<UserProfile> uploadAvatar({
    required List<int> imageBytes,
    required String filename,
  }) async {
    final response = await transport.auth.authorizedMultipart('/v1/me/avatar',
        method: 'PUT',
        fields: const {},
        fileField: 'image',
        fileBytes: imageBytes,
        filename: filename);
    return UserProfile.fromJson(transport.expect(response, 200));
  }

  Future<UserProfile> deleteAvatar() async {
    final response =
        await transport.auth.authorizedRequest('DELETE', '/v1/me/avatar');
    return UserProfile.fromJson(transport.expect(response, 200));
  }

  Future<void> block(String username) async {
    final response = await transport.auth.authorizedRequest(
        'POST', '/v1/profiles/${Uri.encodeComponent(username.trim())}/block');
    transport.expect(response, 204);
  }

  Future<void> unblock(String username) async {
    final response = await transport.auth.authorizedRequest(
        'DELETE', '/v1/profiles/${Uri.encodeComponent(username.trim())}/block');
    transport.expect(response, 204);
  }

  Future<UserSearchPage> followers(String username, {String? cursor}) =>
      _followList(
          '/v1/profiles/${Uri.encodeComponent(username.trim())}/followers',
          cursor: cursor);

  Future<UserSearchPage> following(String username, {String? cursor}) =>
      _followList(
          '/v1/profiles/${Uri.encodeComponent(username.trim())}/following',
          cursor: cursor);

  Future<UserSearchPage> _followList(String path, {String? cursor}) async {
    final uri = Uri(
        path: path,
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response =
        await transport.auth.authorizedRequest('GET', uri.toString());
    return UserSearchPage.fromJson(transport.expect(response, 200));
  }

  Future<void> report({
    required String targetType,
    required String targetId,
    required String reason,
  }) async {
    final response =
        await transport.auth.authorizedRequest('POST', '/v1/reports',
            bodyBytes: utf8.encode(jsonEncode({
              'target_type': targetType,
              'target_id': targetId,
              'reason': reason,
            })));
    transport.expect(response, 201);
  }
}
