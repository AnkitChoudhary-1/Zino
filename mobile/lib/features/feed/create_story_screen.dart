import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb, Uint8List;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import '../../data/auth_api.dart';
import '../../core/platform_io.dart';
import '../../data/social_api.dart';
import '../shared/theme/zino_colors.dart';

class CreateStoryScreen extends StatefulWidget {
  const CreateStoryScreen({
    super.key,
    required this.api,
    required this.onCreated,
    required this.onSessionExpired,
  });

  final SocialApi api;
  final VoidCallback onCreated;
  final VoidCallback onSessionExpired;

  @override
  State<CreateStoryScreen> createState() => _CreateStoryScreenState();
}

class _CreateStoryScreenState extends State<CreateStoryScreen> {
  final _picker = ImagePicker();
  final _caption = TextEditingController();

  Uint8List? _bytes;
  String? _filename;
  String? _videoPath;
  bool _isVideo = false;
  VideoPlayerController? _videoCtrl;

  bool _uploading = false;
  double _progress = 0;
  String _error = '';

  static const int _maxVideoBytes = 500 * 1024 * 1024;

  @override
  void dispose() {
    _videoCtrl?.dispose();
    _caption.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 1440,
        imageQuality: 88,
      );
      if (picked == null) return;
      final raw = await picked.readAsBytes();
      await _videoCtrl?.dispose();
      setState(() {
        _bytes = raw;
        _filename = picked.name;
        _videoPath = null;
        _videoCtrl = null;
        _isVideo = false;
        _error = '';
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load image.');
    }
  }

  Future<void> _pickVideo() async {
    try {
      final picked = await _picker.pickVideo(source: ImageSource.gallery);
      if (picked == null) return;
      if (await picked.length() > _maxVideoBytes) {
        if (mounted) {
          setState(() => _error = 'Choose a video under 500 MB.');
        }
        return;
      }
      final raw = await picked.readAsBytes();
      if (!mounted) return;
      await _videoCtrl?.dispose();
      final ctrl = kIsWeb
          ? VideoPlayerController.networkUrl(Uri.parse(picked.path))
          : videoControllerForFile(picked.path);
      if (ctrl == null) {
        if (mounted) setState(() => _error = 'Video preview unavailable.');
        return;
      }
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.setVolume(0);
      await ctrl.play();
      if (!mounted) {
        ctrl.dispose();
        return;
      }
      setState(() {
        _bytes = raw;
        _filename = picked.name;
        _videoPath = picked.path;
        _videoCtrl = ctrl;
        _isVideo = true;
        _error = '';
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load video.');
    }
  }

  Future<void> _share() async {
    final data = _bytes;
    final name = _filename;
    if (data == null || name == null || _uploading) return;
    setState(() {
      _uploading = true;
      _progress = 0;
      _error = '';
    });
    try {
      await widget.api.createStory(
        bytes: data,
        filename: name,
        caption: _caption.text.trim(),
        onProgress: (sent, total) {
          if (!mounted || total <= 0) return;
          setState(() => _progress = (sent / total).clamp(0.0, 1.0));
        },
      );
      if (!mounted) return;
      widget.onCreated();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not share story. Try again.');
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasMedia = _bytes != null;
    final topPad = MediaQuery.of(context).padding.top;
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return CupertinoPageScaffold(
      backgroundColor: ZinoPalette.ink,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!hasMedia)
            _pickerView()
          else if (_isVideo &&
              _videoCtrl != null &&
              _videoCtrl!.value.isInitialized)
            Center(
              child: AspectRatio(
                aspectRatio: _videoCtrl!.value.aspectRatio.clamp(0.45, 1.91),
                child: VideoPlayer(_videoCtrl!),
              ),
            )
          else
            Image.memory(_bytes!, fit: BoxFit.contain),

          // Top bar
          Positioned(
            top: topPad + 10,
            left: 14,
            right: 14,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _hudButton(
                  icon: LucideIcons.x,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const Text(
                  'New Story',
                  style: TextStyle(
                    color: CupertinoColors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (hasMedia)
                  _hudButton(
                    icon: LucideIcons.trash,
                    onTap: _uploading
                        ? null
                        : () {
                            _videoCtrl?.dispose();
                            setState(() {
                              _bytes = null;
                              _filename = null;
                              _videoPath = null;
                              _videoCtrl = null;
                              _isVideo = false;
                              _error = '';
                            });
                          },
                  )
                else
                  const SizedBox(width: 36),
              ],
            ),
          ),

          // Bottom caption + share controls
          if (hasMedia)
            Positioned(
              left: 14,
              right: 14,
              bottom: bottomPad + 14,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_error.isNotEmpty)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: ZinoPalette.coral.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _error,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (_uploading) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        height: 4,
                        width: double.infinity,
                        color: const Color(0x44FFFFFF),
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: _progress > 0 ? _progress : 0.05,
                          child: Container(color: ZinoPalette.coral),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 46,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            color: const Color(0x88181224),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: const Color(0x44FFFFFF),
                            ),
                          ),
                          child: CupertinoTextField(
                            controller: _caption,
                            maxLength: 280,
                            placeholder: 'Add a caption…',
                            placeholderStyle: const TextStyle(
                              color: Color(0xB8FFFFFF),
                              fontSize: 14,
                            ),
                            style: const TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 14,
                            ),
                            decoration: null,
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      GestureDetector(
                        onTap: _uploading ? null : _share,
                        child: Container(
                          height: 46,
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _uploading
                                ? ZinoPalette.coral.withValues(alpha: 0.6)
                                : ZinoPalette.coral,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: _uploading
                              ? const CupertinoActivityIndicator(
                                  color: CupertinoColors.white,
                                )
                              : const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Share',
                                      style: TextStyle(
                                        color: CupertinoColors.white,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                      ),
                                    ),
                                    SizedBox(width: 6),
                                    Icon(
                                      LucideIcons.send,
                                      color: CupertinoColors.white,
                                      size: 15,
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

          if (!hasMedia && _videoPath == null && _error.isNotEmpty)
            Positioned(
              left: 24,
              right: 24,
              bottom: bottomPad + 40,
              child: Text(
                _error,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: ZinoPalette.coral,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pickerView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ZinoPalette.coral.withValues(alpha: 0.16),
              ),
              child: const Icon(
                LucideIcons.sparkles,
                color: ZinoPalette.coral,
                size: 32,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Share a 24-hour story',
              style: TextStyle(
                color: CupertinoColors.white,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Photos and videos disappear after 24 hours.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFFA79BB8),
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 28),
            _pickButton(
              icon: LucideIcons.image,
              label: 'Photo from Gallery',
              primary: true,
              onTap: () => _pickImage(ImageSource.gallery),
            ),
            const SizedBox(height: 12),
            _pickButton(
              icon: LucideIcons.video,
              label: 'Video from Gallery (up to 500 MB)',
              primary: false,
              onTap: _pickVideo,
            ),
            const SizedBox(height: 12),
            _pickButton(
              icon: LucideIcons.camera,
              label: 'Take a Photo',
              primary: false,
              onTap: () => _pickImage(ImageSource.camera),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pickButton({
    required IconData icon,
    required String label,
    required bool primary,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: primary ? ZinoPalette.coral : const Color(0xFF211A30),
          borderRadius: BorderRadius.circular(16),
          border: primary ? null : Border.all(color: const Color(0xFF312747)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: CupertinoColors.white, size: 18),
            const SizedBox(width: 10),
            Text(
              label,
              style: const TextStyle(
                color: CupertinoColors.white,
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hudButton({required IconData icon, VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0x70181224),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0x30FFFFFF)),
        ),
        child: Icon(icon, color: CupertinoColors.white, size: 17),
      ),
    );
  }
}
