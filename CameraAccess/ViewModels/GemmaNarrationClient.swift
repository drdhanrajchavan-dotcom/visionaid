import Foundation
import HuggingFace
import MLX
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers

@MainActor
final class GemmaNarrationClient: SceneUnderstandingClient {
  enum LoadState: Equatable {
    case idle
    case loading(String)
    case loaded
    case failed(String)

    var title: String {
      switch self {
      case .idle:
        return "Gemma idle"
      case .loading(let progress):
        return progress.isEmpty ? "Downloading Gemma" : "Downloading Gemma: \(progress)"
      case .loaded:
        return "Gemma ready"
      case .failed(let message):
        return "Gemma failed: \(message)"
      }
    }
  }

  private enum GemmaNarrationError: LocalizedError {
    case emptyObservations
    case emptyResponse

    var errorDescription: String? {
      switch self {
      case .emptyObservations:
        return "No observations were available for narration."
      case .emptyResponse:
        return "Gemma returned an empty narration."
      }
    }
  }

  static let shared = GemmaNarrationClient()

  private let configuration = LLMRegistry.gemma3_1B_qat_4bit
  private let generationParameters = GenerateParameters(maxTokens: 100, temperature: 0.3)

  private var containerTask: Task<ModelContainer, Error>?
  private var chatSession: ChatSession?
  private(set) var loadState: LoadState = .idle

  init() {
    #if !targetEnvironment(simulator)
    MLX.GPU.set(cacheLimit: 20 * 1024 * 1024)
    #endif
  }

  func narrate(observations: String) async throws -> String {
    let cleanedObservations = observations.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleanedObservations.isEmpty else {
      throw GemmaNarrationError.emptyObservations
    }

    let session = try await session()
    let response = try await session.respond(to: prompt(for: cleanedObservations))
    let cleanedResponse = sanitize(response)

    guard !cleanedResponse.isEmpty else {
      throw GemmaNarrationError.emptyResponse
    }

    return cleanedResponse
  }

  func preload() async throws {
    _ = try await loadContainer()
  }

  func analyze(_ input: SceneUnderstandingInput) async -> AwarenessMessage {
    do {
      let narration = try await narrate(observations: fallbackObservations(from: input))
      return AwarenessMessage(
        priority: input.question == nil ? inferredPriority(for: narration) : .answer,
        text: narration,
        createdAt: Date()
      )
    } catch {
      return AwarenessMessage(
        priority: .system,
        text: "On-device narration is unavailable right now: \(error.localizedDescription)",
        createdAt: Date()
      )
    }
  }

  private func session() async throws -> ChatSession {
    if let chatSession {
      return chatSession
    }

    let container = try await loadContainer()
    let chatSession = ChatSession(
      container,
      generateParameters: generationParameters
    )
    self.chatSession = chatSession
    return chatSession
  }

  private func loadContainer() async throws -> ModelContainer {
    if let containerTask {
      return try await containerTask.value
    }

    setLoadState(.loading("Starting"))
    let task = Task<ModelContainer, Error> {
      try await #huggingFaceLoadModelContainer(
        configuration: self.configuration,
        progressHandler: self.logProgress
      )
    }
    containerTask = task

    do {
      let container = try await task.value
      setLoadState(.loaded)
      return container
    } catch {
      setLoadState(.failed(error.localizedDescription))
      containerTask = nil
      throw error
    }
  }

  private func logProgress(_ progress: Progress) {
    let percent = Int(progress.fractionCompleted * 100)
    let total = progress.totalUnitCount > 0 ? progress.totalUnitCount : 0
    let completed = progress.completedUnitCount
    let status = total > 0 ? "\(percent)% (\(completed)/\(total))" : "\(percent)%"
    Task { @MainActor in
      self.setLoadState(.loading(status))
    }
    print("[GemmaNarrationClient] download progress: \(percent)% (\(completed)/\(total))")
  }

  private func setLoadState(_ state: LoadState) {
    loadState = state
    NotificationCenter.default.post(name: .gemmaLoadStateDidChange, object: self)
  }

  private func prompt(for observations: String) -> String {
    """
    You are describing a scene to a blind user in 1-2 short sentences.
    Be concrete. Mention objects, detected text, and people in order of importance.
    Do not speculate beyond the observations.
    Observations:
    \(observations)
    Description:
    """
  }

  private func fallbackObservations(from input: SceneUnderstandingInput) -> String {
    var lines: [String] = []

    if let question = input.question?.trimmingCharacters(in: .whitespacesAndNewlines), !question.isEmpty {
      lines.append("User question: \(question)")
    }

    if input.highResolutionFrame != nil {
      lines.append("A high-resolution capture is available for analysis.")
    } else if input.frame != nil {
      lines.append("A live low-resolution frame is available for analysis.")
    } else {
      lines.append("No camera frame is available.")
    }

    if input.trustedContacts.isEmpty {
      lines.append("No trusted contacts are registered.")
    } else {
      lines.append("Trusted contacts on file: \(input.trustedContacts.map(\.name).joined(separator: ", ")).")
    }

    lines.append("The structured Apple Vision observation pipeline is not wired yet in this step.")

    return lines.joined(separator: "\n")
  }

  private func sanitize(_ response: String) -> String {
    let stopMarkers = ["<end_of_turn>", "<turn|>", "<eos>"]
    var text = response.trimmingCharacters(in: .whitespacesAndNewlines)

    for marker in stopMarkers {
      if let range = text.range(of: marker) {
        text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }

    if let sentenceBoundary = sentenceBoundaryIndex(in: text) {
      return String(text[..<sentenceBoundary]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    return text
  }

  private func sentenceBoundaryIndex(in text: String) -> String.Index? {
    var sentenceCount = 0
    for index in text.indices {
      if ".!?".contains(text[index]) {
        sentenceCount += 1
        if sentenceCount == 2 {
          return text.index(after: index)
        }
      }
    }
    return nil
  }

  private func inferredPriority(for text: String) -> AwarenessPriority {
    let lowercased = text.lowercased()
    if lowercased.contains("obstacle")
      || lowercased.contains("stairs")
      || lowercased.contains("step")
      || lowercased.contains("hazard")
      || lowercased.contains("careful")
      || lowercased.contains("warning")
    {
      return .safety
    }

    return .social
  }
}

extension Notification.Name {
  static let gemmaLoadStateDidChange = Notification.Name("gemmaLoadStateDidChange")
}
