import ImageIO
import UIKit
import Vision

struct VisionObservationExtractor {
  func serializeObservations(
    from image: UIImage,
    question: String? = nil,
    trustedContacts: [TrustedContact] = []
  ) async -> String {
    await Task.detached(priority: .userInitiated) {
      var lines: [String] = []

      if let question = question?.trimmingCharacters(in: .whitespacesAndNewlines), !question.isEmpty {
        lines.append("User question: \(question)")
      }

      if trustedContacts.isEmpty {
        lines.append("Trusted contacts: none registered.")
      } else {
        lines.append("Trusted contacts on file: \(trustedContacts.map(\.name).joined(separator: ", ")).")
      }

      guard let cgImage = image.cgImage else {
        lines.append("Image processing: unavailable because the frame could not be converted for Vision.")
        return lines.joined(separator: "\n")
      }

      let textRequest = VNRecognizeTextRequest()
      textRequest.recognitionLevel = .accurate
      textRequest.usesLanguageCorrection = true

      let faceRequest = VNDetectFaceRectanglesRequest()

      let rectangleRequest = VNDetectRectanglesRequest()
      rectangleRequest.maximumObservations = 4
      rectangleRequest.minimumSize = 0.08

      let classifyRequest = VNClassifyImageRequest()

      let handler = VNImageRequestHandler(
        cgImage: cgImage,
        orientation: cgImageOrientation(for: image.imageOrientation),
        options: [:]
      )

      do {
        try handler.perform([textRequest, faceRequest, rectangleRequest, classifyRequest])
      } catch {
        lines.append("Vision processing failed: \(error.localizedDescription)")
        return lines.joined(separator: "\n")
      }

      let textSnippets = (textRequest.results ?? [])
        .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      let uniqueText = Array(NSOrderedSet(array: textSnippets)) as? [String] ?? []

      if uniqueText.isEmpty {
        lines.append("Detected text: none.")
      } else {
        lines.append("Detected text: \(uniqueText.prefix(6).joined(separator: " | ")).")
      }

      let faceCount = faceRequest.results?.count ?? 0
      lines.append("Face count: \(faceCount).")

      let rectangleCount = rectangleRequest.results?.count ?? 0
      lines.append("Prominent rectangles: \(rectangleCount).")

      let labels = (classifyRequest.results ?? [])
        .prefix(3)
        .filter { $0.confidence >= 0.15 }
        .map { "\($0.identifier) (\(Int($0.confidence * 100))%)" }

      if labels.isEmpty {
        lines.append("Detected objects: none confidently classified.")
      } else {
        lines.append("Detected objects: \(labels.joined(separator: ", ")).")
      }

      return lines.joined(separator: "\n")
    }.value
  }

  private func cgImageOrientation(for orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
    switch orientation {
    case .up:
      return .up
    case .upMirrored:
      return .upMirrored
    case .down:
      return .down
    case .downMirrored:
      return .downMirrored
    case .left:
      return .left
    case .leftMirrored:
      return .leftMirrored
    case .right:
      return .right
    case .rightMirrored:
      return .rightMirrored
    @unknown default:
      return .up
    }
  }
}
