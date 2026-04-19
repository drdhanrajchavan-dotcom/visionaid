/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

import AVFoundation
import Combine
import Foundation
import Speech
import SwiftUI
import UIKit

enum AwarenessPriority: String, Codable {
  case safety
  case social
  case answer
  case system

  var label: String {
    switch self {
    case .safety:
      return "Safety"
    case .social:
      return "Social"
    case .answer:
      return "Answer"
    case .system:
      return "Status"
    }
  }

  var tint: Color {
    switch self {
    case .safety:
      return .red
    case .social:
      return .cyan
    case .answer:
      return .green
    case .system:
      return .white
    }
  }
}

struct AwarenessMessage: Identifiable, Equatable {
  let id = UUID()
  let priority: AwarenessPriority
  let text: String
  let createdAt: Date
}

struct TrustedContact: Identifiable, Codable, Equatable {
  let id: UUID
  var name: String
  var consentNote: String
  var imageData: Data?
  var addedAt: Date

  init(id: UUID = UUID(), name: String, consentNote: String, imageData: Data?, addedAt: Date = Date()) {
    self.id = id
    self.name = name
    self.consentNote = consentNote
    self.imageData = imageData
    self.addedAt = addedAt
  }
}

@MainActor
final class TrustedContactStore: ObservableObject {
  @Published private(set) var contacts: [TrustedContact] = []

  private let storageKey = "trusted_contacts_v1"

  init() {
    load()
  }

  func add(name: String, imageData: Data?, consentNote: String) {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty else { return }

    let contact = TrustedContact(
      name: trimmedName,
      consentNote: consentNote,
      imageData: imageData
    )
    contacts.insert(contact, at: 0)
    save()
  }

  func remove(_ contact: TrustedContact) {
    contacts.removeAll { $0.id == contact.id }
    save()
  }

  private func load() {
    guard let data = UserDefaults.standard.data(forKey: storageKey),
      let decoded = try? JSONDecoder().decode([TrustedContact].self, from: data)
    else {
      return
    }
    contacts = decoded
  }

  private func save() {
    guard let data = try? JSONEncoder().encode(contacts) else { return }
    UserDefaults.standard.set(data, forKey: storageKey)
  }
}

struct SceneUnderstandingInput {
  let frame: UIImage?
  let highResolutionFrame: UIImage?
  let question: String?
  let trustedContacts: [TrustedContact]
  let prompt: String
}

@MainActor
protocol SceneUnderstandingClient {
  func analyze(_ input: SceneUnderstandingInput) async -> AwarenessMessage
}

enum NarrationBackend: String, CaseIterable, Identifiable {
  case gemma
  case lmStudio
  case demo

  var id: String { rawValue }

  var title: String {
    switch self {
    case .gemma:
      return "Gemma"
    case .lmStudio:
      return "LM Studio"
    case .demo:
      return "Demo"
    }
  }
}

#if DEBUG
@MainActor
final class DebugNarrationSettings: ObservableObject {
  static let shared = DebugNarrationSettings()

  @Published var selectedBackend: NarrationBackend {
    didSet {
      UserDefaults.standard.set(selectedBackend.rawValue, forKey: storageKey)
    }
  }

  private let storageKey = "debug_narration_backend"

  private init() {
    if let rawValue = UserDefaults.standard.string(forKey: storageKey),
      let backend = NarrationBackend(rawValue: rawValue)
    {
      self.selectedBackend = backend
    } else {
      self.selectedBackend = .gemma
    }
  }
}
#endif

enum SocialAwarenessPrompt {
  static let system = """
  You are an accessibility layer for visually impaired people in social spaces.
  Describe spatial relationships, obstacles, signage, readable text, movement, and actionable social timing.
  Keep the user an active participant. Use neutral, concrete language.
  Never infer attractiveness, emotions, status, race, gender identity, disability, or other sensitive traits.
  Mention trusted contacts only when they were pre-registered with consent and recognition confidence is high.
  Safety alerts interrupt immediately. Social context waits for a natural pause.
  """
}

@MainActor
final class DemoSceneUnderstandingClient: SceneUnderstandingClient {
  private var sampleIndex = 0

  func analyze(_ input: SceneUnderstandingInput) async -> AwarenessMessage {
    sampleIndex += 1

    if let question = input.question, !question.isEmpty {
      return AwarenessMessage(
        priority: .answer,
        text: answer(question, input: input),
        createdAt: Date()
      )
    }

    let contactContext = input.trustedContacts.isEmpty
      ? "No trusted contacts are registered yet."
      : "Trusted contacts on file: \(input.trustedContacts.map(\.name).joined(separator: ", "))."

    let messages = [
      AwarenessMessage(
        priority: .social,
        text: "A small group is ahead and slightly left. Leave a little room before approaching. \(contactContext)",
        createdAt: Date()
      ),
      AwarenessMessage(
        priority: .safety,
        text: "Check the path at knee height before moving. Keep your next step measured.",
        createdAt: Date()
      ),
      AwarenessMessage(
        priority: .social,
        text: "The space in front appears open. If you are joining a conversation, pause near the edge first.",
        createdAt: Date()
      ),
      AwarenessMessage(
        priority: .system,
        text: "Low-rate scene scan is active. Connect a multimodal backend for real person, text, and obstacle detection.",
        createdAt: Date()
      ),
    ]

    return messages[sampleIndex % messages.count]
  }

  private func answer(_ question: String, input: SceneUnderstandingInput) -> String {
    let captureMode = input.highResolutionFrame == nil ? "the live low-resolution frame" : "a higher-resolution capture"
    let contactContext = input.trustedContacts.isEmpty
      ? "No consented face profiles are available."
      : "Consented profiles available: \(input.trustedContacts.map(\.name).joined(separator: ", "))."

    return "Using \(captureMode): \(question) Focus on position, movement, obstacles, and readable text. \(contactContext)"
  }
}

@MainActor
final class LMStudioSceneUnderstandingClient: SceneUnderstandingClient {
  private let model: String
  private let endpoint: URL
  private let fallback: SceneUnderstandingClient
  private let timeout: TimeInterval

  init(
    model: String = "gemma-4-e4b-it",
    endpoint: URL = URL(string: "http://127.0.0.1:1234/v1/chat/completions")!,
    fallback: SceneUnderstandingClient? = nil,
    timeout: TimeInterval = 30
  ) {
    self.model = model
    self.endpoint = endpoint
    self.fallback = fallback ?? DemoSceneUnderstandingClient()
    self.timeout = timeout
  }

  func analyze(_ input: SceneUnderstandingInput) async -> AwarenessMessage {
    guard let image = input.highResolutionFrame ?? input.frame,
      let imageData = image.sceneJPEGData()
    else {
      return await fallback.analyze(input)
    }

    do {
      let requestBody = LMStudioChatRequest(
        model: model,
        messages: [
          LMStudioMessage(
            role: "system",
            content: .text(input.prompt + "\nReturn only strict JSON: {\"priority\":\"safety|social|answer|system\",\"text\":\"...\"}.")
          ),
          LMStudioMessage(
            role: "user",
            content: .parts(makeUserParts(input: input, sceneImageData: imageData))
          ),
        ],
        temperature: 0.2,
        maxTokens: 140
      )

      var request = URLRequest(url: endpoint, timeoutInterval: timeout)
      request.httpMethod = "POST"
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONEncoder().encode(requestBody)

      let (data, response) = try await URLSession.shared.data(for: request)
      guard let httpResponse = response as? HTTPURLResponse,
        200..<300 ~= httpResponse.statusCode
      else {
        return await fallback.analyze(input)
      }

      let chatResponse = try JSONDecoder().decode(LMStudioChatResponse.self, from: data)
      guard let content = chatResponse.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines),
        !content.isEmpty
      else {
        return await fallback.analyze(input)
      }

      if let parsed = parseAwarenessMessage(content, question: input.question) {
        return parsed
      }

      return AwarenessMessage(
        priority: input.question == nil ? inferredPriority(for: content) : .answer,
        text: content,
        createdAt: Date()
      )
    } catch {
      return await fallback.analyze(input)
    }
  }

  private func makeUserParts(input: SceneUnderstandingInput, sceneImageData: Data) -> [LMStudioContentPart] {
    let contactNames = input.trustedContacts.map(\.name)
    let contactSummary = contactNames.isEmpty ? "No trusted contacts are registered." : "Trusted contacts with consent: \(contactNames.joined(separator: ", "))."
    let task: String

    if let question = input.question, !question.isEmpty {
      task = """
      Answer this user question using the scene image: \(question)
      Prioritize spatial relationships, text/signage, obstacles, and concrete social timing.
      \(contactSummary)
      """
    } else {
      task = """
      Analyze the scene image for a visually impaired person.
      Return one concise, actionable observation. Use safety priority only for immediate hazards.
      For social context, mention approach timing and layout without judging people.
      \(contactSummary)
      """
    }

    var parts: [LMStudioContentPart] = [
      .text(task),
      .image(data: sceneImageData, mimeType: "image/jpeg"),
    ]

    for contact in input.trustedContacts.prefix(3) {
      guard let imageData = contact.imageData else { continue }
      parts.append(.text("Consented trusted contact reference photo: \(contact.name). Use only if confidently matching the scene."))
      parts.append(.image(data: imageData, mimeType: "image/jpeg"))
    }

    return parts
  }

  private func parseAwarenessMessage(_ content: String, question: String?) -> AwarenessMessage? {
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    let jsonText: String

    if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start <= end {
      jsonText = String(trimmed[start...end])
    } else {
      jsonText = trimmed
    }

    guard let data = jsonText.data(using: .utf8),
      let decoded = try? JSONDecoder().decode(LMStudioAwarenessResponse.self, from: data)
    else {
      return nil
    }

    let text = decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }

    return AwarenessMessage(
      priority: question == nil ? decoded.priority : .answer,
      text: text,
      createdAt: Date()
    )
  }

  private func inferredPriority(for content: String) -> AwarenessPriority {
    let lowercased = content.lowercased()
    if lowercased.contains("obstacle")
      || lowercased.contains("stairs")
      || lowercased.contains("step")
      || lowercased.contains("hazard")
      || lowercased.contains("careful")
    {
      return .safety
    }
    return .social
  }
}

private struct LMStudioAwarenessResponse: Decodable {
  let priority: AwarenessPriority
  let text: String
}

private struct LMStudioChatRequest: Encodable {
  let model: String
  let messages: [LMStudioMessage]
  let temperature: Double
  let maxTokens: Int

  enum CodingKeys: String, CodingKey {
    case model
    case messages
    case temperature
    case maxTokens = "max_tokens"
  }
}

private struct LMStudioMessage: Encodable {
  let role: String
  let content: LMStudioMessageContent
}

private enum LMStudioMessageContent: Encodable {
  case text(String)
  case parts([LMStudioContentPart])

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .text(let text):
      try container.encode(text)
    case .parts(let parts):
      try container.encode(parts)
    }
  }
}

private struct LMStudioContentPart: Encodable {
  let type: String
  let text: String?
  let imageURL: LMStudioImageURL?

  enum CodingKeys: String, CodingKey {
    case type
    case text
    case imageURL = "image_url"
  }

  static func text(_ text: String) -> LMStudioContentPart {
    LMStudioContentPart(type: "text", text: text, imageURL: nil)
  }

  static func image(data: Data, mimeType: String) -> LMStudioContentPart {
    LMStudioContentPart(
      type: "image_url",
      text: nil,
      imageURL: LMStudioImageURL(url: "data:\(mimeType);base64,\(data.base64EncodedString())")
    )
  }
}

private struct LMStudioImageURL: Encodable {
  let url: String
}

private struct LMStudioChatResponse: Decodable {
  struct Choice: Decodable {
    struct Message: Decodable {
      let content: String
    }

    let message: Message
  }

  let choices: [Choice]
}

private extension UIImage {
  func sceneJPEGData(maxDimension: CGFloat = 768, compressionQuality: CGFloat = 0.72) -> Data? {
    let largestSide = max(size.width, size.height)
    guard largestSide > 0 else {
      return jpegData(compressionQuality: compressionQuality)
    }

    guard largestSide > maxDimension else {
      return jpegData(compressionQuality: compressionQuality)
    }

    let scale = maxDimension / largestSide
    let scaledSize = CGSize(width: size.width * scale, height: size.height * scale)
    let renderer = UIGraphicsImageRenderer(size: scaledSize)
    let scaledImage = renderer.image { _ in
      draw(in: CGRect(origin: .zero, size: scaledSize))
    }
    return scaledImage.jpegData(compressionQuality: compressionQuality)
  }
}

@MainActor
final class SocialAwarenessViewModel: ObservableObject {
  @Published var messages: [AwarenessMessage] = []
  @Published var currentMessage: AwarenessMessage
  @Published var isRunning = false
  @Published var isListeningForQuery = false
  @Published var transcript = ""
  @Published var typedQuestion = ""
  @Published var isConversationActive = false
  @Published var isNaturalPause = true
  @Published var inputError: String?
  @Published var showContactsSheet = false
  @Published var isSpeaking = false
  @Published private(set) var gemmaLoadState: GemmaNarrationClient.LoadState

  let contactStore = TrustedContactStore()

  private let sceneClientOverride: SceneUnderstandingClient?
  private let demoSceneClient = DemoSceneUnderstandingClient()
  private let gemmaNarrationClient = GemmaNarrationClient.shared
  private let lmStudioSceneClient: LMStudioSceneUnderstandingClient
  private let visionObservationExtractor = VisionObservationExtractor()
  private let speaker = AwarenessSpeaker()
  private let speechQuery = SpeechQueryController()
  private let pauseMonitor = ConversationPauseMonitor()
  private var analysisTask: Task<Void, Never>?
  private var frameProvider: (@MainActor () -> UIImage?)?
  private var highResolutionCapture: (@MainActor () async -> UIImage?)?
  private var queuedSocialMessage: AwarenessMessage?
  private var cancellables: Set<AnyCancellable> = []
  private let isUITesting = ProcessInfo.processInfo.arguments.contains("--ui-testing")

  init(sceneClient: SceneUnderstandingClient? = nil) {
    let isUITesting = ProcessInfo.processInfo.arguments.contains("--ui-testing")
    self.sceneClientOverride = sceneClient
    self.lmStudioSceneClient = LMStudioSceneUnderstandingClient(fallback: demoSceneClient)
    self.gemmaLoadState = gemmaNarrationClient.loadState
    self.currentMessage = AwarenessMessage(
      priority: .system,
      text: "Ready. Start awareness when you want quiet scene context.",
      createdAt: Date()
    )
    self.messages = [currentMessage]

    speaker.onSpeakingChanged = { [weak self] speaking in
      Task { @MainActor in
        self?.isSpeaking = speaking
      }
    }

    pauseMonitor.onStateChanged = { [weak self] active, pause, _ in
      Task { @MainActor in
        self?.isConversationActive = active
        self?.isNaturalPause = pause
        if pause {
          self?.deliverQueuedSocialMessage()
        }
      }
    }

    NotificationCenter.default.publisher(for: .gemmaLoadStateDidChange, object: gemmaNarrationClient)
      .sink { [weak self] _ in
        guard let self else { return }
        self.gemmaLoadState = self.gemmaNarrationClient.loadState
      }
      .store(in: &cancellables)
  }

  deinit {
    analysisTask?.cancel()
  }

  func start(
    frameProvider: @escaping @MainActor () -> UIImage?,
    highResolutionCapture: @escaping @MainActor () async -> UIImage?
  ) {
    self.frameProvider = frameProvider
    self.highResolutionCapture = highResolutionCapture

    guard !isRunning else { return }
    isRunning = true

    if !isUITesting {
      pauseMonitor.start()
    }

    analysisTask = Task { [weak self] in
      await self?.runLowFpsSceneLoop()
    }
  }

  func stop() {
    isRunning = false
    analysisTask?.cancel()
    analysisTask = nil
    pauseMonitor.stop()
    speechQuery.stop()
    speaker.stop()
  }

  func refreshNow() {
    Task { [weak self] in
      await self?.sampleScene()
    }
  }

  func repeatLast() {
    guard !isUITesting else { return }
    speaker.speak(currentMessage.text, interrupt: false)
  }

  func preloadGemma() {
    Task { [weak self] in
      guard let self else { return }
      do {
        try await self.gemmaNarrationClient.preload()
      } catch {
        await MainActor.run {
          self.inputError = "Gemma preload failed: \(error.localizedDescription)"
        }
      }
    }
  }

  func submitTypedQuestion() {
    let question = typedQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !question.isEmpty else { return }
    typedQuestion = ""
    answer(question)
  }

  func toggleVoiceQuery() {
    if isListeningForQuery {
      let finalTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
      speechQuery.stop()
      isListeningForQuery = false
      if !finalTranscript.isEmpty {
        answer(finalTranscript)
      }
      if !isUITesting {
        pauseMonitor.start()
      }
      return
    }

    guard !isUITesting else {
      inputError = "Voice input is disabled during UI tests."
      return
    }

    transcript = ""
    inputError = nil
    isListeningForQuery = true
    pauseMonitor.stop()

    Task { [weak self] in
      do {
        try await self?.speechQuery.start { transcript, isFinal in
          Task { @MainActor in
            self?.transcript = transcript
            if isFinal {
              self?.finishVoiceQuery(transcript)
            }
          }
        }
      } catch {
        await MainActor.run {
          self?.inputError = error.localizedDescription
          self?.isListeningForQuery = false
          self?.pauseMonitor.start()
        }
      }
    }
  }

  private func finishVoiceQuery(_ query: String) {
    guard isListeningForQuery else { return }
    speechQuery.stop()
    isListeningForQuery = false
    if !isUITesting {
      pauseMonitor.start()
    }
    answer(query)
  }

  private func runLowFpsSceneLoop() async {
    while !Task.isCancelled {
      try? await Task.sleep(nanoseconds: 5_000_000_000)
      guard !Task.isCancelled else { return }
      await sampleScene()
    }
  }

  private func sampleScene() async {
    guard isRunning else { return }

    let input = SceneUnderstandingInput(
      frame: frameProvider?(),
      highResolutionFrame: nil,
      question: nil,
      trustedContacts: contactStore.contacts,
      prompt: SocialAwarenessPrompt.system
    )

    guard input.frame != nil else { return }
    let message = await analyze(input)
    enqueue(message)
  }

  private func answer(_ question: String) {
    Task { [weak self] in
      guard let self else { return }
      let highResolutionFrame = await self.highResolutionCapture?()
      let input = SceneUnderstandingInput(
        frame: self.frameProvider?(),
        highResolutionFrame: highResolutionFrame,
        question: question,
        trustedContacts: self.contactStore.contacts,
        prompt: SocialAwarenessPrompt.system
      )
      let message = await self.analyze(input)
      self.enqueue(message)
    }
  }

  private func analyze(_ input: SceneUnderstandingInput) async -> AwarenessMessage {
    if let sceneClientOverride {
      return await sceneClientOverride.analyze(input)
    }

    switch selectedNarrationBackend {
    case .demo:
      return await demoSceneClient.analyze(input)
    case .lmStudio:
      return await lmStudioSceneClient.analyze(input)
    case .gemma:
      return await analyzeWithGemma(input)
    }
  }

  private func analyzeWithGemma(_ input: SceneUnderstandingInput) async -> AwarenessMessage {
    guard let image = input.highResolutionFrame ?? input.frame else {
      return await demoSceneClient.analyze(input)
    }

    let observations = await visionObservationExtractor.serializeObservations(
      from: image,
      question: input.question,
      trustedContacts: input.trustedContacts
    )

    do {
      let narration = try await gemmaNarrationClient.narrate(observations: observations)
      return AwarenessMessage(
        priority: input.question == nil ? inferredPriority(for: narration) : .answer,
        text: narration,
        createdAt: Date()
      )
    } catch {
      print("[SocialAwarenessViewModel] Gemma narration failed, falling back to LM Studio: \(error.localizedDescription)")
      return await lmStudioSceneClient.analyze(input)
    }
  }

  private var selectedNarrationBackend: NarrationBackend {
    if isUITesting {
      return .demo
    }

    #if DEBUG
    return DebugNarrationSettings.shared.selectedBackend
    #else
    return .gemma
    #endif
  }

  var showsGemmaStatus: Bool {
    selectedNarrationBackend == .gemma
  }

  var gemmaStatusText: String {
    gemmaLoadState.title
  }

  private func inferredPriority(for content: String) -> AwarenessPriority {
    let lowercased = content.lowercased()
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

  private func enqueue(_ message: AwarenessMessage) {
    currentMessage = message
    messages.insert(message, at: 0)
    messages = Array(messages.prefix(8))

    switch message.priority {
    case .safety, .answer:
      speak(message, interrupt: true)
    case .social:
      if isNaturalPause {
        speak(message, interrupt: false)
      } else {
        queuedSocialMessage = message
      }
    case .system:
      break
    }
  }

  private func deliverQueuedSocialMessage() {
    guard let message = queuedSocialMessage else { return }
    queuedSocialMessage = nil
    speak(message, interrupt: false)
  }

  private func speak(_ message: AwarenessMessage, interrupt: Bool) {
    guard !isUITesting else { return }
    speaker.speak(message.text, interrupt: interrupt)
  }
}

private enum VoiceQueryError: LocalizedError {
  case speechUnavailable
  case permissionDenied

  var errorDescription: String? {
    switch self {
    case .speechUnavailable:
      return "Speech recognition is not available right now."
    case .permissionDenied:
      return "Microphone or speech recognition permission was not granted."
    }
  }
}

private final class SpeechQueryController {
  private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
  private let audioEngine = AVAudioEngine()
  private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
  private var recognitionTask: SFSpeechRecognitionTask?

  func start(onTranscript: @escaping (String, Bool) -> Void) async throws {
    stop()

    guard recognizer?.isAvailable == true else {
      throw VoiceQueryError.speechUnavailable
    }

    guard await requestPermissions() else {
      throw VoiceQueryError.permissionDenied
    }

    let audioSession = AVAudioSession.sharedInstance()
    try audioSession.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .duckOthers])
    try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    recognitionRequest = request

    let inputNode = audioEngine.inputNode
    let recordingFormat = inputNode.outputFormat(forBus: 0)
    inputNode.removeTap(onBus: 0)
    inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
      request.append(buffer)
    }

    audioEngine.prepare()
    try audioEngine.start()

    recognitionTask = recognizer?.recognitionTask(with: request) { [weak self] result, error in
      if let result {
        onTranscript(result.bestTranscription.formattedString, result.isFinal)
      }
      if error != nil || result?.isFinal == true {
        self?.stop()
      }
    }
  }

  func stop() {
    if audioEngine.isRunning {
      audioEngine.stop()
      audioEngine.inputNode.removeTap(onBus: 0)
    }
    recognitionRequest?.endAudio()
    recognitionTask?.cancel()
    recognitionRequest = nil
    recognitionTask = nil
  }

  private func requestPermissions() async -> Bool {
    let speechAllowed = await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { status in
        continuation.resume(returning: status == .authorized)
      }
    }

    let micAllowed = await withCheckedContinuation { continuation in
      requestMicrophonePermission { granted in
        continuation.resume(returning: granted)
      }
    }

    return speechAllowed && micAllowed
  }
}

@MainActor
private final class ConversationPauseMonitor {
  var onStateChanged: ((Bool, Bool, Float) -> Void)?

  private var recorder: AVAudioRecorder?
  private var timer: Timer?
  private var quietTicks = 0
  private let activeThreshold: Float = -38
  private let pauseTicks = 4

  func start() {
    stop()

    requestMicrophonePermission { [weak self] granted in
      guard granted else { return }
      Task { @MainActor in
        self?.startMetering()
      }
    }
  }

  func stop() {
    timer?.invalidate()
    timer = nil
    recorder?.stop()
    recorder = nil
    quietTicks = 0
  }

  private func startMetering() {
    do {
      let audioSession = AVAudioSession.sharedInstance()
      try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .mixWithOthers])
      try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

      let url = FileManager.default.temporaryDirectory.appendingPathComponent("ambient-meter.caf")
      let settings: [String: Any] = [
        AVFormatIDKey: Int(kAudioFormatAppleIMA4),
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.low.rawValue,
      ]
      let recorder = try AVAudioRecorder(url: url, settings: settings)
      recorder.isMeteringEnabled = true
      recorder.record()
      self.recorder = recorder

      timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
        Task { @MainActor in
          self?.updateMeter()
        }
      }
    } catch {
      onStateChanged?(false, true, -160)
    }
  }

  private func updateMeter() {
    guard let recorder else { return }
    recorder.updateMeters()
    let power = recorder.averagePower(forChannel: 0)
    let active = power > activeThreshold
    quietTicks = active ? 0 : quietTicks + 1
    onStateChanged?(active, quietTicks >= pauseTicks, power)
  }
}

private func requestMicrophonePermission(_ completion: @escaping (Bool) -> Void) {
  if #available(iOS 17.0, *) {
    AVAudioApplication.requestRecordPermission(completionHandler: completion)
  } else {
    AVAudioSession.sharedInstance().requestRecordPermission(completion)
  }
}

@MainActor
private final class AwarenessSpeaker: NSObject, AVSpeechSynthesizerDelegate {
  var onSpeakingChanged: ((Bool) -> Void)?

  private let synthesizer = AVSpeechSynthesizer()

  override init() {
    super.init()
    synthesizer.delegate = self
  }

  func speak(_ text: String, interrupt: Bool) {
    if interrupt {
      synthesizer.stopSpeaking(at: .immediate)
    } else if synthesizer.isSpeaking {
      return
    }

    do {
      let audioSession = AVAudioSession.sharedInstance()
      try audioSession.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .mixWithOthers])
      try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
    } catch {
      // Speech can still succeed if the session was already active.
    }

    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
    utterance.volume = 0.35
    utterance.rate = 0.48
    utterance.prefersAssistiveTechnologySettings = true
    synthesizer.speak(utterance)
  }

  func stop() {
    synthesizer.stopSpeaking(at: .immediate)
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
    Task { @MainActor in
      onSpeakingChanged?(true)
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    Task { @MainActor in
      onSpeakingChanged?(false)
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    Task { @MainActor in
      onSpeakingChanged?(false)
    }
  }
}
