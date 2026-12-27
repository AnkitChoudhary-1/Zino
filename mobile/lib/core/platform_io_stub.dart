import 'dart:typed_data';
import 'package:video_player/video_player.dart';

bool get isAndroidPlatform => false;
bool get isIOSPlatform => false;

Future<String?> writeTempFile(String name, Uint8List bytes) async => null;
Future<Uint8List?> readFileBytes(String path) async => null;
Future<bool> fileExists(String path) async => false;
Future<void> deleteFileIfExists(String path) async {}

VideoPlayerController? videoControllerForFile(String path) => null;

Future<String?> readDocFileText(String name) async => null;
Future<void> writeDocFileText(String name, String text) async {}
Future<void> deleteDocFile(String name) async {}
