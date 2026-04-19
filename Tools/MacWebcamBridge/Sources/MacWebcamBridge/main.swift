import AVFoundation
import CoreImage
import Darwin
import Dispatch
import Foundation
import ImageIO
import QuartzCore
import UniformTypeIdentifiers

private let defaultPort: UInt16 = 8765
private let bridgeVersion = "2026-04-18-camera-select-v7"

private final class FrameStore {
  private let lock = NSLock()
  private var latestJPEG: Data?
  private var frameCount = 0
  private var updatedAt: Date?

  func update(_ jpeg: Data) {
    lock.lock()
    latestJPEG = jpeg
    frameCount += 1
    updatedAt = Date()
    lock.unlock()
  }

  func snapshot() -> (jpeg: Data?, frameCount: Int, updatedAt: Date?) {
    lock.lock()
    defer { lock.unlock() }
    return (latestJPEG, frameCount, updatedAt)
  }
}

private final class CameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  private let frameStore: FrameStore
  private let cameraSelector: String?
  private let session = AVCaptureSession()
  private let captureQueue = DispatchQueue(label: "com.meta-glasses-starter.mac-webcam.capture")
  private let ciContext = CIContext()
  private var lastFrameTime: CFTimeInterval = 0

  init(frameStore: FrameStore, cameraSelector: String?) {
    self.frameStore = frameStore
    self.cameraSelector = cameraSelector
  }

  func start() throws -> AVCaptureDevice {
    session.beginConfiguration()
    session.sessionPreset = .medium

    let device = try Self.selectDevice(matching: cameraSelector)

    let input = try AVCaptureDeviceInput(device: device)
    guard session.canAddInput(input) else {
      throw BridgeError.cameraUnavailable
    }
    session.addInput(input)

    let output = AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames = true
    output.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ]
    output.setSampleBufferDelegate(self, queue: captureQueue)

    guard session.canAddOutput(output) else {
      throw BridgeError.cameraUnavailable
    }
    session.addOutput(output)

    session.commitConfiguration()

    DispatchQueue.global(qos: .userInitiated).async { [session] in
      session.startRunning()
    }

    return device
  }

  func stop() {
    session.stopRunning()
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let now = CACurrentMediaTime()
    guard now - lastFrameTime >= 1.0 else { return }
    lastFrameTime = now

    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    let image = CIImage(cvPixelBuffer: pixelBuffer)
    let resized = resizedImage(image, maxSide: 720)
    guard let cgImage = ciContext.createCGImage(resized, from: resized.extent),
      let jpeg = makeJPEG(from: cgImage, quality: 0.62)
    else {
      return
    }

    frameStore.update(jpeg)
  }

  private func resizedImage(_ image: CIImage, maxSide: CGFloat) -> CIImage {
    let largestSide = max(image.extent.width, image.extent.height)
    guard largestSide > maxSide else { return image }
    let scale = maxSide / largestSide
    return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
  }

  private func makeJPEG(from image: CGImage, quality: CGFloat) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
      data,
      UTType.jpeg.identifier as CFString,
      1,
      nil
    ) else {
      return nil
    }

    let options: [CFString: Any] = [
      kCGImageDestinationLossyCompressionQuality: quality
    ]
    CGImageDestinationAddImage(destination, image, options as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
  }

  static func availableDevices() -> [AVCaptureDevice] {
    var deviceTypes: [AVCaptureDevice.DeviceType] = [
      .builtInWideAngleCamera,
      .externalUnknown,
    ]

    if #available(macOS 14.0, *) {
      deviceTypes.append(.continuityCamera)
    }

    let discoveredDevices = AVCaptureDevice.DiscoverySession(
      deviceTypes: deviceTypes,
      mediaType: .video,
      position: .unspecified
    ).devices
    let fallbackDevices = AVCaptureDevice.devices(for: .video)

    var seenIDs = Set<String>()
    return (discoveredDevices + fallbackDevices).filter { device in
      seenIDs.insert(device.uniqueID).inserted
    }
  }

  private static func selectDevice(matching selector: String?) throws -> AVCaptureDevice {
    let devices = availableDevices()
    guard !devices.isEmpty else {
      throw BridgeError.cameraUnavailable
    }

    guard let selector = selector?.trimmingCharacters(in: .whitespacesAndNewlines),
      !selector.isEmpty
    else {
      return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
        ?? AVCaptureDevice.default(for: .video)
        ?? devices[0]
    }

    if let exactMatch = devices.first(where: {
      $0.uniqueID == selector || $0.localizedName.caseInsensitiveCompare(selector) == .orderedSame
    }) {
      return exactMatch
    }

    let normalizedSelector = selector.lowercased()
    if let containsMatch = devices.first(where: {
      $0.localizedName.lowercased().contains(normalizedSelector)
        || $0.uniqueID.lowercased().contains(normalizedSelector)
    }) {
      return containsMatch
    }

    throw BridgeError.cameraSelectionNotFound(selector, devices)
  }
}

private final class WebcamHTTPServer {
  private let frameStore: FrameStore
  private let port: UInt16
  private let cameraName: String
  private let queue = DispatchQueue(label: "com.meta-glasses-starter.mac-webcam.http")
  private var serverSocket: Int32 = -1
  private var acceptSource: DispatchSourceRead?

  init(port: UInt16, frameStore: FrameStore, cameraName: String) {
    self.frameStore = frameStore
    self.port = port
    self.cameraName = cameraName
  }

  deinit {
    acceptSource?.cancel()
    if serverSocket >= 0 {
      close(serverSocket)
    }
  }

  func start() throws {
    serverSocket = socket(AF_INET, SOCK_STREAM, 0)
    guard serverSocket >= 0 else {
      throw BridgeError.network(errnoDescription())
    }

    var reuse: Int32 = 1
    setsockopt(serverSocket, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

    let flags = fcntl(serverSocket, F_GETFL, 0)
    guard flags >= 0, fcntl(serverSocket, F_SETFL, flags | O_NONBLOCK) >= 0 else {
      throw BridgeError.network(errnoDescription())
    }

    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    guard inet_pton(AF_INET, "127.0.0.1", &address.sin_addr) == 1 else {
      throw BridgeError.invalidPort
    }

    let bindResult = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
        Darwin.bind(serverSocket, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bindResult == 0 else {
      throw BridgeError.network(errnoDescription())
    }

    guard listen(serverSocket, SOMAXCONN) == 0 else {
      throw BridgeError.network(errnoDescription())
    }

    let source = DispatchSource.makeReadSource(fileDescriptor: serverSocket, queue: queue)
    source.setEventHandler { [weak self] in
      self?.acceptConnections()
    }
    source.setCancelHandler { [socket = serverSocket] in
      close(socket)
    }
    source.resume()
    acceptSource = source

    print("Mac webcam bridge is serving frames at http://127.0.0.1:\(port)/frame.jpg")
  }

  private func acceptConnections() {
    while true {
      var address = sockaddr()
      var addressLength = socklen_t(MemoryLayout<sockaddr>.size)
      let clientSocket = accept(serverSocket, &address, &addressLength)

      guard clientSocket >= 0 else {
        if errno == EWOULDBLOCK || errno == EAGAIN {
          return
        }
        print("Mac webcam bridge accept failed: \(errnoDescription())")
        return
      }

      DispatchQueue.global(qos: .utility).async { [weak self] in
        guard let self else {
          close(clientSocket)
          return
        }
        self.configureClientSocket(clientSocket)
        self.handle(clientSocket)
      }
    }
  }

  private func configureClientSocket(_ clientSocket: Int32) {
    let flags = fcntl(clientSocket, F_GETFL, 0)
    if flags >= 0 {
      _ = fcntl(clientSocket, F_SETFL, flags & ~O_NONBLOCK)
    }

    var timeout = timeval(tv_sec: 1, tv_usec: 0)
    setsockopt(clientSocket, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(clientSocket, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
  }

  private func handle(_ clientSocket: Int32) {
    var buffer = [UInt8](repeating: 0, count: 4096)
    let byteCount = recv(clientSocket, &buffer, buffer.count, 0)
    let requestData = byteCount > 0 ? Data(buffer.prefix(byteCount)) : nil
    let path = requestPath(from: requestData)
    let response = response(for: path)

    response.withUnsafeBytes { rawBuffer in
      guard let baseAddress = rawBuffer.baseAddress else { return }
      var sent = 0
      while sent < rawBuffer.count {
        let result = Darwin.send(
          clientSocket,
          baseAddress.advanced(by: sent),
          rawBuffer.count - sent,
          0
        )
        guard result > 0 else { return }
        sent += result
      }
    }

    close(clientSocket)
  }

  private func requestPath(from data: Data?) -> String {
    guard let data,
      let request = String(data: data, encoding: .utf8)
    else {
      return "/"
    }

    let firstLine = request.split(whereSeparator: \.isNewline).first.map(String.init) ?? request

    if firstLine.contains("/frame.jpg") {
      return "/frame.jpg"
    }

    if firstLine.contains("/health") {
      return "/health"
    }

    let parts = firstLine.split(separator: " ")
    guard parts.count >= 2 else { return "/" }
    let rawPath = String(parts[1])
    if let url = URL(string: rawPath), let scheme = url.scheme, !scheme.isEmpty {
      return url.path.isEmpty ? "/" : url.path
    }
    return rawPath
  }

  private func response(for path: String) -> Data {
    if path.hasPrefix("/frame.jpg") {
      return frameResponse()
    }

    if path.hasPrefix("/health") {
      return healthResponse()
    }

    return textResponse(
      status: "200 OK",
      body: """
      Mac webcam bridge \(bridgeVersion)

      GET /frame.jpg for the latest JPEG frame.
      GET /health for bridge status.
      """
    )
  }

  private func frameResponse() -> Data {
    let snapshot = frameStore.snapshot()
    guard let jpeg = snapshot.jpeg else {
      return textResponse(status: "503 Service Unavailable", body: "Waiting for the first camera frame.")
    }

    var response = Data()
    response.append(
      """
      HTTP/1.1 200 OK\r
      Content-Type: image/jpeg\r
      Content-Length: \(jpeg.count)\r
      Cache-Control: no-store\r
      Connection: close\r
      \r

      """.data(using: .utf8)!
    )
    response.append(jpeg)
    return response
  }

  private func healthResponse() -> Data {
    let snapshot = frameStore.snapshot()
    let updatedAt = snapshot.updatedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "null"
    return textResponse(
      status: "200 OK",
      contentType: "application/json",
      body: """
      {"ok":true,"version":"\(bridgeVersion)","camera":"\(Self.jsonEscaped(cameraName))","hasFrame":\(snapshot.jpeg != nil),"frameCount":\(snapshot.frameCount),"updatedAt":"\(updatedAt)"}
      """
    )
  }

  private func textResponse(
    status: String,
    contentType: String = "text/plain; charset=utf-8",
    body: String
  ) -> Data {
    let bodyData = Data(body.utf8)
    var response = Data()
    response.append(
      """
      HTTP/1.1 \(status)\r
      Content-Type: \(contentType)\r
      Content-Length: \(bodyData.count)\r
      Cache-Control: no-store\r
      Connection: close\r
      \r

      """.data(using: .utf8)!
    )
    response.append(bodyData)
    return response
  }

  private func errnoDescription() -> String {
    String(cString: strerror(errno))
  }

  private static func jsonEscaped(_ value: String) -> String {
    value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
      .replacingOccurrences(of: "\n", with: "\\n")
  }
}

private enum BridgeError: LocalizedError {
  case cameraPermissionDenied
  case cameraUnavailable
  case cameraSelectionNotFound(String, [AVCaptureDevice])
  case invalidPort
  case network(String)

  var errorDescription: String? {
    switch self {
    case .cameraPermissionDenied:
      return "Camera permission was denied."
    case .cameraUnavailable:
      return "No usable Mac camera was found."
    case .cameraSelectionNotFound(let selector, let devices):
      let available = devices
        .map { "\($0.localizedName) [\($0.uniqueID)]" }
        .joined(separator: ", ")
      return "No camera matched '\(selector)'. Available cameras: \(available)"
    case .invalidPort:
      return "The bridge port is invalid."
    case .network(let message):
      return "Network listener failed: \(message)"
    }
  }
}

private final class BridgeRuntime {
  private let capture: CameraCapture
  private let server: WebcamHTTPServer

  init(capture: CameraCapture, server: WebcamHTTPServer) {
    self.capture = capture
    self.server = server
  }

  func runForever() async throws {
    while !Task.isCancelled {
      _ = capture
      _ = server
      try await Task.sleep(nanoseconds: 3_600_000_000_000)
    }
  }
}

private func requestCameraAccess() async -> Bool {
  switch AVCaptureDevice.authorizationStatus(for: .video) {
  case .authorized:
    return true
  case .notDetermined:
    return await withCheckedContinuation { continuation in
      AVCaptureDevice.requestAccess(for: .video) { granted in
        continuation.resume(returning: granted)
      }
    }
  default:
    return false
  }
}

@main
private enum MacWebcamBridge {
  static func main() async {
    let arguments = BridgeArguments(CommandLine.arguments.dropFirst())

    if arguments.listCameras {
      printAvailableCameras()
      return
    }

    guard await requestCameraAccess() else {
      print("Camera permission is not available. Allow Terminal or the running app in System Settings > Privacy & Security > Camera, then restart the bridge.")
      Foundation.exit(EXIT_FAILURE)
    }

    let frameStore = FrameStore()
    let capture = CameraCapture(frameStore: frameStore, cameraSelector: arguments.cameraSelector)

    do {
      let selectedCamera = try capture.start()
      let server = WebcamHTTPServer(
        port: arguments.port,
        frameStore: frameStore,
        cameraName: selectedCamera.localizedName
      )
      try server.start()
      let runtime = BridgeRuntime(capture: capture, server: server)
      print("Mac webcam bridge \(bridgeVersion)")
      print("Camera: \(selectedCamera.localizedName) [\(selectedCamera.uniqueID)]")
      print("Listening on http://127.0.0.1:\(arguments.port)")
      print("Keep this process running while the iOS Simulator app is open.")
      try await runtime.runForever()
    } catch {
      capture.stop()
      print("Unable to start Mac webcam bridge: \(error.localizedDescription)")
      Foundation.exit(EXIT_FAILURE)
    }
  }

  private static func printAvailableCameras() {
    let devices = CameraCapture.availableDevices()
    guard !devices.isEmpty else {
      print("No video cameras found.")
      return
    }

    print("Available cameras:")
    for (index, device) in devices.enumerated() {
      print("\(index + 1). \(device.localizedName)")
      print("   id: \(device.uniqueID)")
      print("   type: \(device.deviceType.rawValue)")
    }
  }
}

private struct BridgeArguments {
  let port: UInt16
  let cameraSelector: String?
  let listCameras: Bool

  init(_ rawArguments: ArraySlice<String>) {
    var arguments = Array(rawArguments)
    listCameras = arguments.contains("--list-cameras")
    arguments.removeAll { $0 == "--list-cameras" }

    if let first = arguments.first, let parsedPort = UInt16(first) {
      port = parsedPort
      arguments.removeFirst()
    } else {
      port = defaultPort
    }

    cameraSelector = arguments.isEmpty ? nil : arguments.joined(separator: " ")
  }
}
