import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

/// A line of text in a photo and where it is, in pixels.
typedef PhotoLine = ({String text, Rect box});

/// A photo with the text that was recognised in it.
class ReadPhoto {
  const ReadPhoto({required this.jpeg, required this.lines});

  /// Upright, and without the metadata of the original, which can hold the
  /// place it was taken.
  final Uint8List jpeg;

  /// Empty when no text was found.
  final List<PhotoLine> lines;
}

abstract interface class PhotoReader {
  /// Null when the user closes the camera or gallery without a photo. Throws a
  /// [PhotoFailure] when it does not work.
  Future<ReadPhoto?> take({required bool camera});
}

class PhotoFailure implements Exception {
  const PhotoFailure(this.message);

  /// Written for the user.
  final String message;
}

/// The phone's camera and gallery. The text is recognised on the phone.
class DevicePhotoReader implements PhotoReader {
  static const _native = MethodChannel('docme/photo_text');

  @override
  Future<ReadPhoto?> take({required bool camera}) async {
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: camera ? ImageSource.camera : ImageSource.gallery,
        requestFullMetadata: false,
      );
    } on PlatformException catch (e) {
      throw PhotoFailure(switch (e.code) {
        'camera_access_denied' || 'camera_access_restricted' =>
          'Allow the camera for DocMe in your device settings, or choose a '
              'photo instead.',
        'photo_access_denied' || 'photo_access_restricted' =>
          'Allow photos for DocMe in your device settings, or take a photo '
              'instead.',
        'no_available_camera' => 'No camera was found. Choose a photo instead.',
        _ => 'The photo could not be opened. Please try again.',
      });
    }
    if (file == null) return null;
    try {
      final read = (await _native.invokeMapMethod<String, Object?>(
        'read',
        file.path,
      ))!;
      return ReadPhoto(
        jpeg: read['jpeg']! as Uint8List,
        lines: [
          for (final line in (read['lines']! as List).cast<Map>())
            (
              text: line['text'] as String,
              box: Rect.fromLTRB(
                line['left'] as double,
                line['top'] as double,
                line['right'] as double,
                line['bottom'] as double,
              ),
            ),
        ],
      );
    } on PlatformException {
      throw const PhotoFailure(
        'This photo could not be read. Please try another one.',
      );
    } finally {
      // A copy the picker made for the app, not the one in the gallery.
      await File(file.path).delete().then((_) {}, onError: (_) {});
    }
  }
}
