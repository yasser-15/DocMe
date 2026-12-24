import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../data/photo_reader.dart';
import 'not_available.dart';

/// Asks for a photo, then shows it so that the user can compare it with what
/// was read.
class PhotoCard extends StatefulWidget {
  const PhotoCard({
    super.key,
    required this.reader,
    required this.photo,
    required this.title,
    required this.message,
    required this.onPhoto,
  });

  final PhotoReader reader;
  final ReadPhoto? photo;

  /// Shown until there is a photo.
  final String title;
  final String message;
  final ValueChanged<ReadPhoto> onPhoto;

  @override
  State<PhotoCard> createState() => _PhotoCardState();
}

class _PhotoCardState extends State<PhotoCard> {
  bool _busy = false;

  Future<void> _take() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final camera = await showCupertinoModalPopup<bool>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Take a photo'),
          ),
          CupertinoActionSheetAction(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Choose a photo'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
    if (camera == null || !mounted) return;
    setState(() => _busy = true);
    ReadPhoto? photo;
    String? problem;
    try {
      photo = await widget.reader.take(camera: camera);
    } on PhotoFailure catch (failure) {
      problem = failure.message;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (photo != null) widget.onPhoto(photo);
    if (problem != null) {
      await showNotAvailable(context, title: 'No photo', message: problem);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final photo = widget.photo;
    return ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          if (photo == null)
            Row(
              spacing: 14,
              children: [
                const AccentIcon(
                  icon: CupertinoIcons.camera_fill,
                  accent: DocMeAccent.primary,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        widget.title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: tokens.ink,
                        ),
                      ),
                      Text(
                        widget.message,
                        style: TextStyle(fontSize: 14, color: tokens.inkMuted),
                      ),
                    ],
                  ),
                ),
              ],
            )
          else
            ClipRRect(
              borderRadius: const BorderRadius.all(Radius.circular(14)),
              child: Image.memory(
                photo.jpeg,
                height: 260,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                semanticLabel: 'Your photo',
              ),
            ),
          // Its own node, or screen readers merge it with the rest of the card.
          Semantics(
            container: true,
            child: DocMeButton.quiet(
              context,
              icon: CupertinoIcons.camera,
              label: _busy
                  ? 'Reading the photo…'
                  : photo == null
                  ? 'Add a photo'
                  : 'Use another photo',
              onTap: _busy ? null : _take,
            ),
          ),
        ],
      ),
    );
  }
}
