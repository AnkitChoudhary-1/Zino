import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

bool get isAndroidPlatform => Platform.isAndroid;
bool get isIOSPlatform => Platform.isIOS;

// These files live in the app sandbox, outside the shared Documents directory.
Future<void> stageAttachment(String id, List<int> bytes) async {
  final dir = await getApplicationSupportDirectory();
  final file = File('${dir.path}/outbox/$id');
  await file.parent.create(recursive: true);
  await file.writeAsBytes(bytes, flush: true);
}

Stream<List<int>> openAttachment(String id) async* {
  final dir = await getApplicationSupportDirectory();
  yield* File('${dir.path}/outbox/$id').openRead();
}

Future<void> removeAttachment(String id) async {
  final dir = await getApplicationSupportDirectory();
  await deleteFileIfExists('${dir.path}/outbox/$id');
}

Future<String?> writeTempFile(String name, Uint8List bytes) async {
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

Future<Uint8List?> readFileBytes(String path) async {
  final f = File(path);
  if (!await f.exists()) return null;
  return f.readAsBytes();
}

Future<bool> fileExists(String path) => File(path).exists();

Future<void> deleteFileIfExists(String path) async {
  final f = File(path);
  if (await f.exists()) await f.delete();
}

VideoPlayerController? videoControllerForFile(String path) =>
    VideoPlayerController.file(File(path));

Future<String?> readDocFileText(String name) async {
  final dir = await getApplicationDocumentsDirectory();
  final f = File('${dir.path}/$name');
  if (!await f.exists()) return null;
  return f.readAsString();
}

Future<void> writeDocFileText(String name, String text) async {
  final dir = await getApplicationDocumentsDirectory();
  final f = File('${dir.path}/$name');
  await f.writeAsString(text);
}

Future<List<String>> listCachedDocuments() async {
  // On desktop the Documents directory is shared with other applications.
  if (!Platform.isAndroid && !Platform.isIOS) return const [];
  final dir = await getApplicationDocumentsDirectory();
  final names = <String>[];
  await for (final entry in dir.list(followLinks: false)) {
    if (entry is! File) continue;
    final name = entry.uri.pathSegments.last;
    if (RegExp(
            r'^zino_cache_[a-zA-Z0-9_-]+_(feed_(explore|following)|profile_[a-zA-Z0-9_]+)\.json$')
        .hasMatch(name)) {
      names.add(name);
    }
  }
  return names;
}

Future<void> deleteDocFile(String name) async {
  final dir = await getApplicationDocumentsDirectory();
  final f = File('${dir.path}/$name');
  if (await f.exists()) await f.delete();
}
