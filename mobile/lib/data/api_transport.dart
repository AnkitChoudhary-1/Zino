import 'dart:convert';

import 'package:http/http.dart' as http;
import 'auth_api.dart';

class SocialException implements Exception {
  final String message;
  const SocialException(this.message);
  @override
  String toString() => message;
}

/// Shared HTTP/response transport layer used by all feature APIs.
class ApiTransport {
  const ApiTransport(this.auth);

  final AuthApi auth;

  Map<String, dynamic> expect(http.Response response, int status) {
    if (response.statusCode == status) {
      if (status == 204) {
        return const {};
      }
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      throw const SocialException('Unexpected response from the server.');
    }
    throw SocialException(errorMessage(response));
  }

  String errorMessage(http.Response response) {
    String? code;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        code = decoded['error'] as String?;
      }
    } catch (_) {}
    switch (code) {
      case 'username_taken':
        return 'That username is already taken.';
      case 'invalid_username':
        return 'Use 3–30 lowercase letters, numbers, or underscores for the username.';
      case 'invalid_display_name':
        return 'Display name must be 60 characters or fewer.';
      case 'invalid_bio':
        return 'Bio must be 300 characters or fewer.';
      case 'invalid_caption':
        return 'Caption must be 2,200 characters or fewer.';
      case 'invalid_comment':
        return 'Comment must be 1–1,000 characters.';
      case 'invalid_message':
        return 'Message must be 1–2,000 characters.';
      case 'invalid_query':
        return 'Search for 1–50 characters.';
      case 'image_too_large':
        return 'Choose an image under 5 MB.';
      case 'invalid_image':
        return 'Choose a valid JPEG or PNG image.';
      case 'image_required':
        return 'Choose a photo first.';
      case 'media_not_configured':
        return 'Photo uploads are not available right now.';
      case 'cannot_follow_self':
        return 'You cannot follow yourself.';
      case 'cannot_block_self':
        return 'You cannot block yourself.';
      case 'cannot_message_self':
        return 'You cannot message yourself.';
      case 'invalid_report':
        return 'Enter a reason between 1 and 500 characters.';
      case 'not_found':
        return 'That profile, post, or conversation was not found.';
      default:
        return 'Could not complete the request. Please try again.';
    }
  }
}
