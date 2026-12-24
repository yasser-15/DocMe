import Flutter
import UIKit
import Vision

/// `read(path)`: the photo upright, at a sensible size and as a new JPEG, together with
/// the lines of text in it. A new JPEG carries none of the original's metadata, such as
/// where it was taken. The text is recognised on the phone.
enum PhotoText {
  /// Small print on an A4 page stays readable, and the file stays under 3 MB.
  private static let longSide: CGFloat = 2400

  static func register(with messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "docme/photo_text", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "read", let path = call.arguments as? String else {
          return result(FlutterMethodNotImplemented)
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let photo = read(path)
          DispatchQueue.main.async {
            result(photo ?? FlutterError(code: "unreadable", message: nil, details: nil))
          }
        }
      }
  }

  private static func read(_ path: String) -> [String: Any]? {
    guard let original = UIImage(contentsOfFile: path) else { return nil }
    let scale = min(1, longSide / max(original.size.width, original.size.height))
    let size = CGSize(
      width: (original.size.width * scale).rounded(),
      height: (original.size.height * scale).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    // Drawing applies the orientation.
    let photo = UIGraphicsImageRenderer(size: size, format: format).image { _ in
      original.draw(in: CGRect(origin: .zero, size: size))
    }
    guard let jpeg = photo.jpegData(compressionQuality: 0.8), let image = photo.cgImage
    else { return nil }

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["en-US", "fr-FR"]
    // It would turn names of medicines into everyday words.
    request.usesLanguageCorrection = false
    // Without text the photo is still of use, so this is not an error.
    try? VNImageRequestHandler(cgImage: image).perform([request])
    let lines = (request.results ?? []).compactMap { line -> [String: Any]? in
      guard let text = line.topCandidates(1).first?.string else { return nil }
      // From 0 to 1, starting at the bottom left.
      let box = line.boundingBox
      return [
        "text": text,
        "left": Double(box.minX * size.width),
        "top": Double((1 - box.maxY) * size.height),
        "right": Double(box.maxX * size.width),
        "bottom": Double((1 - box.minY) * size.height),
      ]
    }
    return ["jpeg": FlutterStandardTypedData(bytes: jpeg), "lines": lines]
  }
}
