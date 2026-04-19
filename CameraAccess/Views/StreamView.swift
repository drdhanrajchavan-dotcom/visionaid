/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

//
// StreamView.swift
//
// Main UI for video streaming from Meta wearable devices using the DAT SDK.
// This view demonstrates the complete streaming API: video streaming with real-time display, photo capture,
// and error handling.
//

import MWDATCore
import SwiftUI
import UIKit

struct StreamView: View {
  @ObservedObject var viewModel: StreamSessionViewModel
  @ObservedObject var wearablesVM: WearablesViewModel
  @StateObject private var socialAwarenessViewModel = SocialAwarenessViewModel()
#if DEBUG && targetEnvironment(simulator)
  @StateObject private var macWebcamBridge = MacWebcamBridgeClient()
#endif

  private var displayFrame: UIImage? {
#if DEBUG && targetEnvironment(simulator)
    macWebcamBridge.currentFrame ?? viewModel.currentVideoFrame
#else
    viewModel.currentVideoFrame
#endif
  }

  var body: some View {
    ZStack {
      // Black background for letterboxing/pillarboxing
      Color.black
        .edgesIgnoringSafeArea(.all)

      // Video backdrop
      if let videoFrame = displayFrame {
        GeometryReader { geometry in
          Image(uiImage: videoFrame)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .edgesIgnoringSafeArea(.all)
      } else {
        ProgressView()
          .scaleEffect(1.5)
          .foregroundColor(.white)
      }

      // Bottom controls layer
      VStack {
#if DEBUG && targetEnvironment(simulator)
        MacWebcamBridgeStatusView(
          statusText: macWebcamBridge.statusText,
          isConnected: macWebcamBridge.isConnected
        )
#endif
        SocialAwarenessOverlayView(viewModel: socialAwarenessViewModel)
        Spacer()
      }

      VStack {
        Spacer()
        ControlsView(viewModel: viewModel)
      }
      .padding(.all, 24)
    }
    .onDisappear {
#if DEBUG && targetEnvironment(simulator)
      macWebcamBridge.stop()
#endif
      socialAwarenessViewModel.stop()
      Task {
        if viewModel.streamingStatus != .stopped {
          await viewModel.stopSession()
        }
      }
    }
    .onAppear {
#if DEBUG && targetEnvironment(simulator)
      macWebcamBridge.start()
#endif
      socialAwarenessViewModel.start(
        frameProvider: {
#if DEBUG && targetEnvironment(simulator)
          macWebcamBridge.currentFrame ?? viewModel.currentVideoFrame
#else
          viewModel.currentVideoFrame
#endif
        },
        highResolutionCapture: {
#if DEBUG && targetEnvironment(simulator)
          if let frame = await macWebcamBridge.captureFrame() {
            return frame
          }
#endif
          return await viewModel.capturePhotoForAnalysis()
        }
      )
    }
    // Show captured photos from DAT SDK in a preview sheet
    .sheet(isPresented: $viewModel.showPhotoPreview) {
      if let photo = viewModel.capturedPhoto {
        PhotoPreviewView(
          photo: photo,
          onDismiss: {
            viewModel.dismissPhotoPreview()
          }
        )
      }
    }
  }
}

#if DEBUG && targetEnvironment(simulator)
@MainActor
private final class MacWebcamBridgeClient: ObservableObject {
  @Published private(set) var currentFrame: UIImage?
  @Published private(set) var statusText = "Mac camera bridge idle"
  @Published private(set) var isConnected = false

  private let frameURL = URL(string: "http://127.0.0.1:8765/frame.jpg")!
  private let pollIntervalNanoseconds: UInt64 = 1_200_000_000
  private var pollTask: Task<Void, Never>?

  func start() {
    guard pollTask == nil else { return }
    statusText = "Looking for Mac camera bridge"

    pollTask = Task { [weak self] in
      guard let self else { return }
      while !Task.isCancelled {
        let result = await self.fetchFrame()
        if Task.isCancelled { return }

        if case .image(let image) = result {
          self.currentFrame = image
          self.isConnected = true
          self.statusText = "Using Mac laptop camera"
        } else {
          self.isConnected = false
          self.statusText = result.statusText
        }

        try? await Task.sleep(nanoseconds: self.pollIntervalNanoseconds)
      }
    }
  }

  func stop() {
    pollTask?.cancel()
    pollTask = nil
    isConnected = false
    statusText = "Mac camera bridge idle"
  }

  func captureFrame() async -> UIImage? {
    if case .image(let image) = await fetchFrame() {
      return image
    }
    return currentFrame
  }

  private func fetchFrame() async -> FrameFetchResult {
    var request = URLRequest(url: frameURL)
    request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    request.timeoutInterval = 2.5

    do {
      let (data, response) = try await URLSession.shared.data(for: request)
      guard let httpResponse = response as? HTTPURLResponse else {
        return .failed("Mac bridge response was not HTTP")
      }
      guard httpResponse.statusCode == 200 else {
        return .failed("Mac bridge returned \(httpResponse.statusCode)")
      }
      guard let image = await Self.decodeImage(from: data) else {
        let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "unknown"
        return .failed("Restart Mac bridge; got \(contentType) instead of image")
      }
      return .image(image)
    } catch let error as URLError {
      return .failed("Mac bridge error \(error.errorCode)")
    } catch {
      return .failed("Mac bridge request failed")
    }
  }

  private nonisolated static func decodeImage(from data: Data) async -> UIImage? {
    await Task.detached(priority: .utility) {
      UIImage(data: data)
    }.value
  }

  private enum FrameFetchResult {
    case image(UIImage)
    case failed(String)

    var statusText: String {
      switch self {
      case .image:
        return "Using Mac laptop camera"
      case .failed(let message):
        return message
      }
    }
  }
}

private struct MacWebcamBridgeStatusView: View {
  let statusText: String
  let isConnected: Bool

  var body: some View {
    Label(statusText, systemImage: isConnected ? "web.camera.fill" : "web.camera")
      .font(.system(size: 12, weight: .semibold))
      .foregroundColor(.white)
      .padding(.horizontal, 10)
      .frame(height: 32)
      .background((isConnected ? Color.green : Color.black).opacity(0.58))
      .cornerRadius(8)
      .padding(.top, 10)
      .padding(.horizontal, 16)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}
#endif

// Extracted controls for clarity
struct ControlsView: View {
  @ObservedObject var viewModel: StreamSessionViewModel
  var body: some View {
    // Controls row
    HStack(spacing: 8) {
      CustomButton(
        title: "Stop awareness",
        style: .destructive,
        isDisabled: false
      ) {
        Task {
          await viewModel.stopSession()
        }
      }

      // Photo button
      CircleButton(icon: "camera.fill", text: nil) {
        viewModel.capturePhoto()
      }
      .accessibilityIdentifier("capture_photo_button")
    }
  }
}
