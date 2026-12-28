import 'dart:typed_data';
import 'package:video_player/video_player.dart';

bool get isAndroidPlatform => false;
bool get isIOSPlatform => false;

final _attachments = <String, List<int>>{};
Future<void> stageAttachment(String id, List<int> bytes) async {
  _attachments[id] = bytes;
}
Stream<List<int>> openAttachment(String id) => Stream.value(_attachments[id]!);
Future<void> removeAttachment(String id) async {
  _attachments.remove(id);
}

Future<String?> writeTempFile(String name, Uint8List bytes) async => null;
Future<Uint8List?> readFileBytes(String path) async => null;
Future<bool> fileExists(String path) async => false;
Future<void> deleteFileIfExists(String path) async {}

VideoPlayerController? videoControllerForFile(String path) => null;

Future<String?> readDocFileText(String name) async => null;
Future<void> writeDocFileText(String name, String text) async {}
Future<void> deleteDocFile(String name) async {}
Future<List<String>> listCachedDocuments() async => const [];
