import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../../core/platform_io.dart';
import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import '../../data/auth_api.dart';
import '../../data/social_api.dart';
import '../shared/widgets/mention_suggestions.dart';
import '../shared/theme/zino_colors.dart';

class PickedImage {
  final Uint8List bytes;
  final String filename;
  final String? filePath;
  const PickedImage(this.bytes, this.filename, {this.filePath});

  bool get isGif => filename.toLowerCase().endsWith('.gif');
  bool get isVideo {
    final lower = filename.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.webm');
  }
}

typedef PickImage = Future<PickedImage?> Function();

class CreatePostScreen extends StatefulWidget {
  const CreatePostScreen({
    super.key,
    required this.api,
    required this.onPosted,
    required this.onSessionExpired,
    this.pickImage,
    this.showCloseButton = false,
  });

  final SocialApi api;
  final VoidCallback onPosted;
  final VoidCallback onSessionExpired;
  final PickImage? pickImage;
  final bool showCloseButton;

  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen> {
  static const int _maxImages = 10;

  final caption = TextEditingController();
  final location = TextEditingController();
  final altController = TextEditingController();
  final pageController = PageController();
  final List<PickedImage> images = [];
  final List<String> altTexts = [];
  int currentIndex = 0;
  bool busy = false;
  bool showAdvanced = false;
  bool commentsDisabled = false;
  bool hideLikeCount = false;
  bool sharingDisabled = false;
  bool scheduleEnabled = false;
  DateTime scheduledAt = DateTime.now().add(const Duration(hours: 2));
  String visibility = 'default';
  String aspectMode = 'original';
  double? uploadProgress;
  String notice = '';
  bool hasSavedDraft = false;
  VideoPlayerController? _videoPreview;
  String? _videoPreviewPath;

  @override
  void initState() {
    super.initState();
    if (widget.pickImage == null) {
      _checkDraft();
    }
  }

  Future<void> _checkDraft() async {
    if (kIsWeb) return;
    try {
      final text = await readDocFileText('zino_post_draft.json');
      if (text != null && mounted) {
        setState(() => hasSavedDraft = true);
      }
    } catch (_) {}
  }

  Future<void> _saveDraft() async {
    if (kIsWeb) return;
    try {
      final data = {
        'caption': caption.text,
        'location': location.text,
        'visibility': visibility,
        'aspectMode': aspectMode,
        'commentsDisabled': commentsDisabled,
        'hideLikeCount': hideLikeCount,
        'sharingDisabled': sharingDisabled,
        'altTexts': altTexts,
      };
      await writeDocFileText('zino_post_draft.json', jsonEncode(data));
    } catch (_) {}
  }

  Future<void> _restoreDraft() async {
    if (kIsWeb) return;
    try {
      final raw = await readDocFileText('zino_post_draft.json');
      if (raw == null) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        caption.text = data['caption'] as String? ?? '';
        location.text = data['location'] as String? ?? '';
        visibility = data['visibility'] as String? ?? 'default';
        aspectMode = data['aspectMode'] as String? ?? 'original';
        commentsDisabled = data['commentsDisabled'] == true;
        hideLikeCount = data['hideLikeCount'] == true;
        sharingDisabled = data['sharingDisabled'] == true;
        hasSavedDraft = false;
        notice = 'Draft restored. Re-select media to share.';
      });
    } catch (_) {}
  }

  Future<void> _clearDraft() async {
    if (kIsWeb) return;
    try {
      await deleteDocFile('zino_post_draft.json');
      if (mounted) setState(() => hasSavedDraft = false);
    } catch (_) {}
  }

  Future<void> _handleClose() async {
    final dirty = caption.text.trim().isNotEmpty ||
        location.text.trim().isNotEmpty ||
        images.isNotEmpty;
    if (!dirty || widget.pickImage != null) {
      Navigator.of(context).pop();
      return;
    }
    final choice = await showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Save draft?'),
        content:
            const Text('Keep your caption and settings for later.'),
        actions: [
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, 'discard'),
            child: const Text('Discard'),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: const Text('Save draft'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'save') {
      await _saveDraft();
    } else {
      await _clearDraft();
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _syncAltController() {
    while (altTexts.length < images.length) {
      altTexts.add('');
    }
    if (currentIndex >= 0 && currentIndex < altTexts.length) {
      altController.text = altTexts[currentIndex];
    } else {
      altController.text = '';
    }
  }

  @override
  void dispose() {
    _disposeVideoPreview();
    caption.dispose();
    location.dispose();
    altController.dispose();
    pageController.dispose();
    super.dispose();
  }

  void _disposeVideoPreview() {
    _videoPreview?.dispose();
    _videoPreview = null;
    _videoPreviewPath = null;
  }

  Future<void> _initVideoPreview(String? path) async {
    if (path == null || path == _videoPreviewPath) return;
    _disposeVideoPreview();
    try {
      final ctrl = kIsWeb
          ? VideoPlayerController.networkUrl(Uri.parse(path))
          : videoControllerForFile(path);
      if (ctrl == null) return;
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.setVolume(0);
      await ctrl.play();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _videoPreview = ctrl;
        _videoPreviewPath = path;
      });
    } catch (_) {
      // Fall back to static video card if preview fails on device.
    }
  }

  Future<void> _pickPhotos() async {
    if (busy || images.length >= _maxImages) return;
    setState(() => notice = '');
    try {
      if (widget.pickImage != null) {
        final picked = await widget.pickImage!();
        if (picked == null || !mounted) return;
        setState(() => images.add(picked));
        return;
      }
      final remaining = _maxImages - images.length;
      final files = await ImagePicker().pickMultiImage(
        limit: remaining > 1 ? remaining : null,
      );
      if (files.isEmpty || !mounted) return;
      final added = <PickedImage>[];
      for (final file in files.take(remaining)) {
        final bytes = await file.readAsBytes();
        added.add(PickedImage(
          bytes,
          file.name.isEmpty ? 'upload.jpg' : file.name,
          filePath: file.path,
        ));
      }
      if (!mounted || added.isEmpty) return;
      _disposeVideoPreview();
      setState(() {
        images.removeWhere((e) => e.isVideo);
        images.addAll(added);
      });
    } catch (_) {
      if (mounted) setState(() => notice = 'Unable to select those photos.');
    }
  }

  Future<void> _takePhoto() async {
    if (busy || images.length >= _maxImages) return;
    setState(() => notice = '');
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 88,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      _disposeVideoPreview();
      setState(() {
        images.removeWhere((e) => e.isVideo);
        images.add(PickedImage(
          bytes,
          file.name.isEmpty ? 'camera.jpg' : file.name,
          filePath: file.path,
        ));
      });
    } catch (_) {
      if (mounted) setState(() => notice = 'Unable to open camera.');
    }
  }

  Future<void> _pickVideo() async {
    if (busy || images.length >= _maxImages) return;
    setState(() => notice = '');
    try {
      final file = await ImagePicker().pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 5),
      );
      if (file == null || !mounted) return;
      if (await file.length() > (500 << 20)) {
        if (mounted) setState(() => notice = 'Video must be 500 MB or smaller.');
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final name = file.name.isEmpty ? 'video.mp4' : file.name;
      setState(() {
        images
          ..clear()
          ..add(PickedImage(bytes, name, filePath: file.path));
        currentIndex = 0;
      });
      await _initVideoPreview(file.path);
    } catch (_) {
      if (mounted) setState(() => notice = 'Unable to select that video.');
    }
  }

  void _removeAt(int idx) {
    final removedVideo = images[idx].isVideo;
    setState(() {
      images.removeAt(idx);
      if (removedVideo) _disposeVideoPreview();
      if (currentIndex >= images.length && images.isNotEmpty) {
        currentIndex = images.length - 1;
      } else if (images.isEmpty) {
        currentIndex = 0;
      }
    });
  }

  void _moveSlide(int from, int to) {
    if (to < 0 || to >= images.length || from == to) return;
    setState(() {
      final item = images.removeAt(from);
      images.insert(to, item);
      currentIndex = to;
    });
    if (pageController.hasClients) {
      pageController.jumpToPage(to);
    }
  }

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (busy) return;
    if (images.isEmpty) {
      setState(() => notice = 'Choose at least one photo or video first.');
      return;
    }
    if (caption.text.trim().runes.length > 2200) {
      setState(() => notice = 'Caption must be 2,200 characters or fewer.');
      return;
    }
    setState(() {
      busy = true;
      uploadProgress = 0.0;
      notice = '';
    });
    try {
      await widget.api.createPostMultiple(
        images: [
          for (final img in images) (bytes: img.bytes, filename: img.filename),
        ],
        caption: caption.text.trim(),
        commentsDisabled: commentsDisabled,
        hideLikeCount: hideLikeCount,
        sharingDisabled: sharingDisabled,
        visibility: visibility,
        aspectMode: aspectMode,
        location: location.text.trim(),
        publishedAt: scheduleEnabled ? scheduledAt : null,
        altTexts: altTexts.isNotEmpty ? List<String>.from(altTexts) : null,
        onProgress: widget.pickImage != null
            ? null
            : (sent, total) {
                if (!mounted || total <= 0) return;
                final next = (sent / total).clamp(0.0, 1.0);
                if (uploadProgress == null || (next - uploadProgress!).abs() >= 0.02 || next == 1.0) {
                  setState(() => uploadProgress = next);
                }
              },
      );
      if (!mounted) return;
      _disposeVideoPreview();
      if (widget.pickImage == null) await _clearDraft();
      if (!mounted) return;
      setState(() {
        images.clear();
        altTexts.clear();
        altController.clear();
        currentIndex = 0;
        caption.clear();
        location.clear();
        commentsDisabled = false;
        hideLikeCount = false;
        sharingDisabled = false;
        scheduleEnabled = false;
        visibility = 'default';
        aspectMode = 'original';
        uploadProgress = null;
      });
      widget.onPosted();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => notice = 'Could not share the post. Tap Share to retry.');
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          uploadProgress = null;
        });
      }
    }
  }

  Widget _switchRow(
    ZinoPalette palette, {
    required Key key,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11.5, color: palette.textMuted),
                ),
              ],
            ),
          ),
          CupertinoSwitch(
            key: key,
            value: value,
            activeTrackColor: ZinoPalette.coral,
            onChanged: busy ? null : onChanged,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final videoCtrl = _videoPreview;
    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: palette.surface,
        middle: Text(
          images.length > 1
              ? 'New post (${images.length}/$_maxImages)'
              : 'New post',
        ),
        leading: widget.showCloseButton
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: busy ? null : _handleClose,
                child: const Text('Cancel'),
              )
            : null,
        trailing: CupertinoButton(
          key: const ValueKey('share-post'),
          padding: EdgeInsets.zero,
          onPressed: busy ? null : _submit,
          child: busy
              ? const CupertinoActivityIndicator()
              : const Text(
                  'Share',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ZinoPalette.coral,
                  ),
                ),
        ),
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (hasSavedDraft && images.isEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: ZinoPalette.coral.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: ZinoPalette.coral.withValues(alpha: 0.35)),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'You have a saved draft',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: ZinoPalette.coral,
                        ),
                      ),
                    ),
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      onPressed: _restoreDraft,
                      child: const Text('Resume',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: ZinoPalette.coral)),
                    ),
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                      onPressed: _clearDraft,
                      child: Text('Discard',
                          style: TextStyle(
                              fontSize: 12.5, color: palette.textMuted)),
                    ),
                  ],
                ),
              ),
            if (busy && uploadProgress != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Uploading…',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: palette.text,
                          ),
                        ),
                        Text(
                          '${(uploadProgress! * 100).round()}%',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: ZinoPalette.coral,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        height: 6,
                        color: palette.border,
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: uploadProgress!.clamp(0.04, 1.0),
                          child: Container(color: ZinoPalette.coral),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    notice,
                    style: const TextStyle(color: ZinoPalette.coral),
                  ),
                ),
              ),
            if (images.isEmpty)
              GestureDetector(
                key: const ValueKey('choose-photo'),
                onTap: _pickPhotos,
                child: Container(
                  height: 250,
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: palette.border),
                  ),
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.images,
                          size: 38, color: palette.textMuted),
                      const SizedBox(height: 10),
                      Text(
                        'Tap to choose photos or video',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: palette.text,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Up to $_maxImages photos · Videos up to 500 MB',
                        style:
                            TextStyle(fontSize: 12.5, color: palette.textMuted),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              Stack(
                children: [
                  SizedBox(
                    height: 300,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: PageView.builder(
                        controller: pageController,
                        itemCount: images.length,
                        onPageChanged: (i) {
                          setState(() {
                            currentIndex = i;
                            _syncAltController();
                          });
                        },
                        itemBuilder: (ctx, i) {
                          if (images[i].isVideo) {
                            if (videoCtrl != null &&
                                videoCtrl.value.isInitialized) {
                              return Container(
                                color: const Color(0xFF181224),
                                alignment: Alignment.center,
                                child: AspectRatio(
                                  aspectRatio: videoCtrl.value.aspectRatio
                                      .clamp(0.56, 1.91),
                                  child: VideoPlayer(videoCtrl),
                                ),
                              );
                            }
                            return Container(
                              color: const Color(0xFF181224),
                              alignment: Alignment.center,
                              child: const Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(LucideIcons.video,
                                      size: 40, color: ZinoPalette.coral),
                                  SizedBox(height: 8),
                                  Text(
                                    'Video ready to share',
                                    style: TextStyle(
                                      color: CupertinoColors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }
                          return Image.memory(
                            images[i].bytes,
                            fit: BoxFit.cover,
                            width: double.infinity,
                          );
                        },
                      ),
                    ),
                  ),
                  if (images.length > 1)
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xAA000000),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${currentIndex + 1} / ${images.length}',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 10,
                    left: 10,
                    child: GestureDetector(
                      onTap: busy ? null : () => _removeAt(currentIndex),
                      child: Container(
                        width: 30,
                        height: 30,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(
                          color: Color(0xAA000000),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          LucideIcons.x,
                          size: 16,
                          color: CupertinoColors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (images.length > 1) ...[
                const SizedBox(height: 10),
                SizedBox(
                  height: 64,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: images.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (ctx, i) {
                      final active = i == currentIndex;
                      return GestureDetector(
                        onTap: () {
                          setState(() => currentIndex = i);
                          if (pageController.hasClients) {
                            pageController.jumpToPage(i);
                          }
                        },
                        child: Container(
                          width: 60,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color:
                                  active ? ZinoPalette.coral : palette.border,
                              width: active ? 2 : 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.memory(images[i].bytes, fit: BoxFit.cover),
                              if (i == 0)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: Container(
                                    color: const Color(0xBBDC3054),
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 1),
                                    child: const Text(
                                      'Cover',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: CupertinoColors.white,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      minimumSize: Size.zero,
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(999),
                      onPressed: busy || currentIndex == 0
                          ? null
                          : () => _moveSlide(currentIndex, currentIndex - 1),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(LucideIcons.chevron_left,
                              size: 14, color: palette.text),
                          const SizedBox(width: 2),
                          Text('Move left',
                              style:
                                  TextStyle(fontSize: 12, color: palette.text)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      minimumSize: Size.zero,
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(999),
                      onPressed: busy || currentIndex >= images.length - 1
                          ? null
                          : () => _moveSlide(currentIndex, currentIndex + 1),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Move right',
                              style:
                                  TextStyle(fontSize: 12, color: palette.text)),
                          const SizedBox(width: 2),
                          Icon(LucideIcons.chevron_right,
                              size: 14, color: palette.text),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              if (images.isNotEmpty) ...[
                const SizedBox(height: 10),
                CupertinoTextField(
                  key: const ValueKey('post-alt-text'),
                  controller: altController,
                  placeholder:
                      'Alt text for slide ${currentIndex + 1} (accessibility, optional)',
                  maxLength: 300,
                  onChanged: (v) {
                    while (altTexts.length < images.length) {
                      altTexts.add('');
                    }
                    altTexts[currentIndex] = v;
                  },
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: palette.border),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      'Crop',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: palette.textMuted,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: CupertinoSlidingSegmentedControl<String>(
                        groupValue: aspectMode,
                        onValueChanged: (v) {
                          if (v != null && !busy) {
                            setState(() => aspectMode = v);
                          }
                        },
                        children: const {
                          'original':
                              Text('Original', style: TextStyle(fontSize: 12)),
                          '1:1': Text('1:1', style: TextStyle(fontSize: 12)),
                          '4:5': Text('4:5', style: TextStyle(fontSize: 12)),
                          '16:9': Text('16:9', style: TextStyle(fontSize: 12)),
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(12),
                    onPressed: busy || images.length >= _maxImages
                        ? null
                        : _pickPhotos,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(LucideIcons.image_plus,
                            size: 15, color: palette.text),
                        const SizedBox(width: 5),
                        Text(
                          images.isEmpty ? 'Choose photo' : 'Add more',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: CupertinoButton(
                    key: const ValueKey('take-photo'),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(12),
                    onPressed:
                        busy || images.length >= _maxImages ? null : _takePhoto,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(LucideIcons.camera, size: 15, color: palette.text),
                        const SizedBox(width: 5),
                        Text(
                          'Camera',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: CupertinoButton(
                    key: const ValueKey('choose-video'),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(12),
                    onPressed:
                        busy || images.length >= _maxImages ? null : _pickVideo,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(LucideIcons.video,
                            size: 15, color: ZinoPalette.coral),
                        const SizedBox(width: 5),
                        Text(
                          'Video',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            CupertinoTextField(
              key: const ValueKey('caption'),
              controller: caption,
              placeholder: 'Write a caption… (@mention or #tag)',
              maxLines: 5,
              minLines: 3,
              maxLength: 2200,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.border),
              ),
            ),
            const SizedBox(height: 8),
            MentionSuggestions(api: widget.api, controller: caption),
            const SizedBox(height: 10),
            CupertinoTextField(
              key: const ValueKey('post-location'),
              controller: location,
              placeholder: 'Add location (optional)',
              maxLength: 120,
              prefix: Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Icon(LucideIcons.map_pin,
                    size: 16, color: palette.textMuted),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.border),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.border),
              ),
              child: Column(
                children: [
                  GestureDetector(
                    key: const ValueKey('advanced-settings-toggle'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => showAdvanced = !showAdvanced),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 13),
                      child: Row(
                        children: [
                          Icon(LucideIcons.sliders_horizontal,
                              size: 16, color: ZinoPalette.coral),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'Advanced settings',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: palette.text,
                              ),
                            ),
                          ),
                          Icon(
                            showAdvanced
                                ? LucideIcons.chevron_up
                                : LucideIcons.chevron_down,
                            size: 17,
                            color: palette.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (showAdvanced)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(height: 0.6, color: palette.border),
                          const SizedBox(height: 10),
                          Text(
                            'Audience',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: palette.textMuted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          CupertinoSlidingSegmentedControl<String>(
                            groupValue: visibility,
                            onValueChanged: (v) {
                              if (v != null && !busy) {
                                setState(() => visibility = v);
                              }
                            },
                            children: const {
                              'default': Text('Everyone',
                                  style: TextStyle(fontSize: 12.5)),
                              'followers': Text('Followers',
                                  style: TextStyle(fontSize: 12.5)),
                              'only_me': Text('Only me',
                                  style: TextStyle(fontSize: 12.5)),
                            },
                          ),
                          const SizedBox(height: 8),
                          _switchRow(
                            palette,
                            key: const ValueKey('toggle-comments-disabled'),
                            title: 'Turn off commenting',
                            subtitle: 'Hide and block new comments on this post',
                            value: commentsDisabled,
                            onChanged: (v) =>
                                setState(() => commentsDisabled = v),
                          ),
                          _switchRow(
                            palette,
                            key: const ValueKey('toggle-hide-likes'),
                            title: 'Hide like count',
                            subtitle: 'Only you will see the exact number of likes',
                            value: hideLikeCount,
                            onChanged: (v) => setState(() => hideLikeCount = v),
                          ),
                          _switchRow(
                            palette,
                            key: const ValueKey('toggle-sharing-disabled'),
                            title: 'Disable sharing',
                            subtitle: 'Prevent others from creating share links',
                            value: sharingDisabled,
                            onChanged: (v) =>
                                setState(() => sharingDisabled = v),
                          ),
                          _switchRow(
                            palette,
                            key: const ValueKey('toggle-schedule-post'),
                            title: 'Schedule post',
                            subtitle: 'Keep hidden until a future date & time',
                            value: scheduleEnabled,
                            onChanged: (v) =>
                                setState(() => scheduleEnabled = v),
                          ),
                          if (scheduleEnabled)
                            Container(
                              height: 150,
                              margin: const EdgeInsets.only(top: 6),
                              decoration: BoxDecoration(
                                color: palette.phoneBg,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: palette.border),
                              ),
                              child: CupertinoDatePicker(
                                mode: CupertinoDatePickerMode.dateAndTime,
                                initialDateTime: scheduledAt,
                                minimumDate: DateTime.now()
                                    .add(const Duration(minutes: 5)),
                                onDateTimeChanged: (d) =>
                                    setState(() => scheduledAt = d),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
