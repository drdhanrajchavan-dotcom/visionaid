/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

import AVFoundation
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

  let contactStore = TrustedContactStore()

  private let sceneClient: SceneUnderstandingClient
  private let speaker = AwarenessSpeaker()
  private let speechQuery = SpeechQueryController()
  private let pauseMonitor = ConversationPauseMonitor()
  private var analysisTask: Task<Void, Never>?
  private var frameProvider: (@MainActor () -> UIImage?)?
  private var highResolutionCapture: (@MainActor () async -> UIImage?)?
  private var queuedSocialMessage: AwarenessMessage?
  private let isUITesting = ProcessInfo.processInfo.arguments.contains("--ui-testing")

  init(sceneClient: SceneUnderstandingClient? = nil) {
    self.sceneClient = sceneClient ?? DemoSceneUnderstandingClient()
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
    let message = await sceneClient.analyze(input)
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
      let message = await self.sceneClient.analyze(input)
      self.enqueue(message)
    }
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
