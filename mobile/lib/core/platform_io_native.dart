import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

bool get isAndroidPlatform => Platform.isAndroid;
bool get isIOSPlatform => Platform.isIOS;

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

Future<void> deleteDocFile(String name) async {
  final dir = await getApplicationDocumentsDirectory();
  final f = File('${dir.path}/$name');
  if (await f.exists()) await f.delete();
}
