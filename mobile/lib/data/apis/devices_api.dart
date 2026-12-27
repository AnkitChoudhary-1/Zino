import 'dart:convert';

import '../api_transport.dart';
import '../models/social_models.dart';

class DevicesApi {
  const DevicesApi(this.transport);

  final ApiTransport transport;

  Future<NotificationPage> notifications({String? cursor}) async {
    final uri = Uri(
        path: '/v1/notifications',
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await transport.auth.authorizedRequest('GET', uri.toString());
    return NotificationPage.fromJson(transport.expect(response, 200));
  }

  Future<int> unreadNotifications() async {
    final response = await transport.auth.authorizedRequest(
        'GET', '/v1/notifications/unread-count');
    final data = transport.expect(response, 200);
    return (data['count'] as num?)?.toInt() ?? 0;
  }

  Future<void> markNotificationsRead({String? id}) async {
    final body = <String, dynamic>{if (id != null) 'id': id};
    final response = await transport.auth.authorizedRequest(
        'POST', '/v1/notifications/read',
        bodyBytes: utf8.encode(jsonEncode(body)));
    transport.expect(response, 204);
  }

  Future<void> registerDevice(String token, {String platform = 'android'}) async {
    try {
      await transport.auth.authorizedRequest(
        'POST',
        '/v1/devices',
        bodyBytes: utf8.encode(jsonEncode({'token': token, 'platform': platform})),
      );
    } catch (_) {
      // Best-effort push registration.
    }
  }

  Future<void> unregisterDevice(String token) async {
    try {
      await transport.auth.authorizedRequest(
        'DELETE',
        '/v1/devices',
        bodyBytes: utf8.encode(jsonEncode({'token': token})),
      );
    } catch (_) {
      // Best-effort cleanup on logout.
    }
  }

  Future<Map<String, bool>> notificationPrefs() async {
    final response =
        await transport.auth.authorizedRequest('GET', '/v1/me/notification-prefs');
    final json = transport.expect(response, 200);
    return {
      'likes': json['likes'] as bool? ?? true,
      'comments': json['comments'] as bool? ?? true,
      'follows': json['follows'] as bool? ?? true,
      'dms': json['dms'] as bool? ?? true,
    };
  }

  Future<Map<String, bool>> updateNotificationPrefs(
      Map<String, bool> patch) async {
    final response = await transport.auth.authorizedRequest(
      'PATCH',
      '/v1/me/notification-prefs',
      bodyBytes: utf8.encode(jsonEncode(patch)),
    );
    final json = transport.expect(response, 200);
    return {
      'likes': json['likes'] as bool? ?? true,
      'comments': json['comments'] as bool? ?? true,
      'follows': json['follows'] as bool? ?? true,
      'dms': json['dms'] as bool? ?? true,
    };
  }

}
