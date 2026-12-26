import 'dart:typed_data';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/backend.dart';
import '../connections/browser.dart';
import '../connections/parts.dart';

/// Add, remove and order the photos patients see.
class PhotosSection extends StatefulWidget {
  const PhotosSection({super.key, required this.office, required this.photos});

  final Office office;
  final List<ProviderPhoto> photos;

  @override
  State<PhotosSection> createState() => _PhotosSectionState();
}

/// A chosen photo that is not on the server yet.
class _Upload {
  _Upload(this.image);

  final Uint8List image;

  /// Null while it is waiting or being sent.
  String? problem;
}

class _PhotosSectionState extends State<PhotosSection> {
  static const _most = 8;
  static const _spacing = 12.0;

  final List<_Upload> _uploads = [];
  bool _sending = false;

  /// While the server changes the order or removes one.
  bool _busy = false;

  Office get _office => widget.office;

  Future<void> _add() async {
    final List<XFile> picked;
    try {
      picked = await browser.pickPhotos();
    } on Exception {
      if (!mounted) return;
      await showNotAvailable(
        context,
        title: 'No photo added',
        message: 'Your browser could not open it. Try another photo.',
      );
      return;
    }
    final room = _most - widget.photos.length - _uploads.length;
    for (final file in picked.take(room)) {
      _uploads.add(_Upload(await file.readAsBytes()));
    }
    if (!mounted) return;
    setState(() {});
    final sending = _send();
    if (picked.length > room) {
      await showNotAvailable(
        context,
        title: 'Not all photos were added',
        message:
            'You can have $_most photos. Remove one to make room for another.',
      );
    }
    await sending;
  }

  /// Sends what is waiting, one after the other, so that they stay in order.
  Future<void> _send() async {
    if (_sending) return;
    _sending = true;
    while (true) {
      final next = _uploads.where((upload) => upload.problem == null);
      if (next.isEmpty) break;
      final upload = next.first;
      final result = await _office.provider.addPhoto(
        _office.session,
        upload.image,
      );
      if (result case Err(:final failure)) {
        upload.problem = failure.message;
      } else {
        await _office.loadAccount();
        _uploads.remove(upload);
      }
      if (!mounted) return;
      setState(() {});
    }
    _sending = false;
  }

  Future<void> _change(Future<Result<Object?>> Function() change) async {
    setState(() => _busy = true);
    final result = await change();
    // Also after a failure: the photos may have changed elsewhere.
    await _office.loadAccount();
    if (!mounted) return;
    setState(() => _busy = false);
    await saved(context, Future.value(result.failureOrNull));
  }

  Future<void> _remove(ProviderPhoto photo) async {
    final sure = await confirm(
      context,
      title: 'Remove this photo?',
      message: 'Patients will no longer see it.',
      action: 'Remove',
    );
    if (!sure || !mounted) return;
    await _change(() => _office.provider.deletePhoto(_office.session, photo));
  }

  Future<void> _move(ProviderPhoto photo, int to) => _change(() {
    final order = [
      for (final p in widget.photos)
        if (p.id != photo.id) p,
    ]..insert(to, photo);
    return _office.provider.orderPhotos(_office.session, order);
  });

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos;
    final waiting = _uploads.where((upload) => upload.problem == null).length;
    final isFull = photos.length + _uploads.length >= _most;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        MutedText(
          photos.isEmpty
              ? 'Photos of you and your clinic help patients choose.'
              : 'Patients see the first photo in the list of doctors. Drag a '
                    'photo, or use its arrows, to change the order.',
        ),
        if (photos.isNotEmpty || _uploads.isNotEmpty)
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = ((constraints.maxWidth + _spacing) / 152)
                  .floor()
                  .clamp(1, 4);
              final width =
                  (constraints.maxWidth - _spacing * (columns - 1)) / columns;
              return Wrap(
                spacing: _spacing,
                runSpacing: _spacing,
                children: [
                  for (final (i, photo) in photos.indexed)
                    SizedBox(width: width, child: _photo(photo, i, width)),
                  for (final upload in _uploads)
                    SizedBox(width: width, child: _upload(upload)),
                ],
              );
            },
          ),
        if (waiting > 0)
          Semantics(
            liveRegion: true,
            child: MutedText(
              waiting == 1
                  ? 'Adding a photo…'
                  : 'Adding photos, $waiting to go…',
            ),
          ),
        DocMeButton.quiet(
          context,
          label: isFull
              ? 'You have $_most photos, the most possible'
              : 'Add photos',
          icon: CupertinoIcons.camera,
          onTap: isFull ? null : _add,
        ),
      ],
    );
  }

  Widget _photo(ProviderPhoto photo, int index, double width) {
    final tokens = DocMeTokens.of(context);
    final count = widget.photos.length;
    final number = index + 1;
    final picture = _Frame(
      child: Image.network(
        '${_office.provider.resolve(photo.path)}',
        fit: BoxFit.cover,
        semanticLabel:
            'Photo $number of $count${photo.isFromGoogle ? ', from Google' : ''}',
        errorBuilder: (_, _, _) =>
            Center(child: Icon(CupertinoIcons.photo, color: tokens.inkMuted)),
      ),
    );
    return DragTarget<ProviderPhoto>(
      onWillAcceptWithDetails: (dragged) =>
          !_busy && dragged.data.id != photo.id,
      onAcceptWithDetails: (dragged) => _move(dragged.data, index),
      builder: (context, over, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LongPressDraggable(
            data: photo,
            // Long enough to scroll the page with a finger on a photo.
            delay: const Duration(milliseconds: 200),
            feedback: SizedBox(
              width: width,
              child: Opacity(opacity: 0.85, child: picture),
            ),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: over.isEmpty ? 1 : 0.5,
              child: picture,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: MutedText(
              '${index == 0 ? 'First' : 'Photo $number'}'
              '${photo.isFromGoogle ? ', Google' : ''}',
            ),
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              IconAction(
                icon: CupertinoIcons.arrow_left,
                label: 'Move photo $number forward',
                onTap: _busy || index == 0
                    ? null
                    : () => _move(photo, index - 1),
              ),
              IconAction(
                icon: CupertinoIcons.arrow_right,
                label: 'Move photo $number back',
                onTap: _busy || number == count
                    ? null
                    : () => _move(photo, index + 1),
              ),
              IconAction(
                icon: CupertinoIcons.trash,
                label: 'Remove photo $number',
                onTap: _busy ? null : () => _remove(photo),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _upload(_Upload upload) {
    final problem = upload.problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        _Frame(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Opacity(
                opacity: 0.4,
                child: Image.memory(
                  upload.image,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
              if (problem == null) const CupertinoActivityIndicator(),
            ],
          ),
        ),
        if (problem != null) ...[
          ProblemText(problem),
          DocMeButton.quiet(
            context,
            label: 'Try again',
            onTap: () {
              setState(() => upload.problem = null);
              _send();
            },
          ),
          DocMeButton.quiet(
            context,
            label: 'Leave it out',
            onTap: () => setState(() => _uploads.remove(upload)),
          ),
        ],
      ],
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: const BorderRadius.all(Radius.circular(18)),
    child: AspectRatio(
      aspectRatio: 4 / 3,
      child: ColoredBox(
        color: DocMeTokens.of(context).surfaceMuted,
        child: child,
      ),
    ),
  );
}
