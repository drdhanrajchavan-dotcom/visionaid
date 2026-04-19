/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

import Foundation
import MWDATCore
import MWDATMockDevice
import SwiftUI
import XCTest

@testable import CameraAccess

// Integration coverage for the current VisionAid streaming and capture flow.
class ViewModelIntegrationTests: XCTestCase {

  private var mockDevice: MockRaybanMeta?
  private var cameraKit: MockCameraKit?

  private struct StreamSnapshot: CustomStringConvertible {
    let streamingStatus: StreamingStatus
    let isStreaming: Bool
    let hasReceivedFirstFrame: Bool
    let currentVideoFrame: UIImage?
    let capturedPhoto: UIImage?
    let showPhotoPreview: Bool
    let showError: Bool
    let errorMessage: String
    let showPhotoCaptureError: Bool
    let isCapturingPhoto: Bool
    let hasActiveDevice: Bool
    let isDeviceSessionReady: Bool

    var description: String {
      "status=\(streamingStatus), isStreaming=\(isStreaming), firstFrame=\(hasReceivedFirstFrame), "
        + "hasFrame=\(currentVideoFrame != nil), hasPhoto=\(capturedPhoto != nil), "
        + "showPhotoPreview=\(showPhotoPreview), showError=\(showError), error='\(errorMessage)', "
        + "showPhotoCaptureError=\(showPhotoCaptureError), isCapturingPhoto=\(isCapturingPhoto), "
        + "hasActiveDevice=\(hasActiveDevice), sessionReady=\(isDeviceSessionReady)"
    }
  }

  override func setUp() async throws {
    try await super.setUp()
    try? Wearables.configure()

    MockDeviceKit.shared.enable(
      config: MockDeviceKitConfig(initiallyRegistered: true, initialPermissionsGranted: true)
    )

    // Pair mock device and set up camera kit
    let pairedMockDevice = MockDeviceKit.shared.pairRaybanMeta()
    mockDevice = pairedMockDevice
    cameraKit = pairedMockDevice.services.camera

    // Power on and unfold the device to make it available
    pairedMockDevice.powerOn()
    pairedMockDevice.unfold()
    pairedMockDevice.don()

    // Wait for device to be available in Wearables
    try await Task.sleep(nanoseconds: 1_000_000_000)
  }

  override func tearDown() async throws {
    MockDeviceKit.shared.disable()
    mockDevice = nil
    cameraKit = nil
    try await super.tearDown()
  }

  // MARK: - Video Streaming Flow Tests

  func testVideoStreamingFlow() async throws {
    guard let camera = cameraKit else {
      XCTFail("Mock device and camera should be available")
      return
    }

    guard let videoURL = Bundle.main.url(forResource: "plant", withExtension: "mp4")
    else {
      XCTFail("Test resources not found")
      return
    }

    // Setup camera feed
    camera.setCameraFeed(fileURL: videoURL)

    let viewModel = await makeViewModel()

    // Initially not streaming
    var snapshot = await makeSnapshot(viewModel)
    XCTAssertEqual(snapshot.streamingStatus, .stopped)
    XCTAssertFalse(snapshot.isStreaming)
    XCTAssertFalse(snapshot.hasReceivedFirstFrame)
    XCTAssertNil(snapshot.currentVideoFrame)

    // Start streaming session
    await viewModel.handleStartStreaming()

    // Verify streaming is active and receiving frames
    snapshot = try await waitForSnapshot(viewModel, timeout: 15) {
      $0.hasReceivedFirstFrame || $0.showError
    }
    XCTAssertFalse(snapshot.showError, "\(snapshot)")
    XCTAssertTrue(snapshot.hasActiveDevice)
    XCTAssertTrue(snapshot.isDeviceSessionReady)
    XCTAssertTrue(snapshot.isStreaming, "\(snapshot)")
    XCTAssertTrue(snapshot.hasReceivedFirstFrame, "\(snapshot)")
    XCTAssertNotNil(snapshot.currentVideoFrame, "\(snapshot)")
    XCTAssertTrue([.streaming, .waiting].contains(snapshot.streamingStatus), "\(snapshot)")

    // Stop streaming
    await viewModel.stopSession()

    // Wait for session to stop
    try await Task.sleep(nanoseconds: 1_000_000_000)

    // Verify streaming stopped (allow for final states to be stopped or waiting)
    snapshot = await makeSnapshot(viewModel)
    XCTAssertFalse(snapshot.isStreaming)
    XCTAssertTrue([.stopped, .waiting].contains(snapshot.streamingStatus))
  }

  // MARK: - Photo Capture Flow Tests

  func testStreamingAndPhotoCaptureFlow() async throws {
    guard let camera = cameraKit else {
      XCTFail("Mock device and camera should be available")
      return
    }

    guard let videoURL = Bundle.main.url(forResource: "plant", withExtension: "mp4"),
      let imageURL = Bundle.main.url(forResource: "plant_capture", withExtension: "jpg")
    else {
      XCTFail("Test resources not found")
      return
    }

    // Setup camera feed
    camera.setCameraFeed(fileURL: videoURL)
    camera.setCapturedImage(fileURL: imageURL)

    let viewModel = await makeViewModel()

    // Initially not streaming
    var snapshot = await makeSnapshot(viewModel)
    XCTAssertEqual(snapshot.streamingStatus, .stopped)
    XCTAssertFalse(snapshot.isStreaming)
    XCTAssertFalse(snapshot.hasReceivedFirstFrame)
    XCTAssertNil(snapshot.currentVideoFrame)

    // Start streaming session
    await viewModel.handleStartStreaming()

    // Verify streaming is active and receiving frames
    snapshot = try await waitForSnapshot(viewModel, timeout: 15) {
      $0.hasReceivedFirstFrame || $0.showError
    }
    XCTAssertFalse(snapshot.showError, "\(snapshot)")
    XCTAssertTrue(snapshot.hasActiveDevice)
    XCTAssertTrue(snapshot.isDeviceSessionReady)
    XCTAssertTrue(snapshot.isStreaming, "\(snapshot)")
    XCTAssertTrue(snapshot.hasReceivedFirstFrame, "\(snapshot)")
    XCTAssertNotNil(snapshot.currentVideoFrame, "\(snapshot)")
    XCTAssertTrue([.streaming, .waiting].contains(snapshot.streamingStatus), "\(snapshot)")

    // Capture photo while streaming
    await MainActor.run {
      viewModel.capturePhoto()
    }

    // Verify photo captured while maintaining stream (allow for some timing flexibility)
    snapshot = try await waitForSnapshot(viewModel, timeout: 20) {
      $0.capturedPhoto != nil || $0.showPhotoCaptureError || $0.showError
    }
    XCTAssertFalse(snapshot.showError, "\(snapshot)")
    XCTAssertFalse(snapshot.showPhotoCaptureError, "\(snapshot)")
    XCTAssertTrue(snapshot.capturedPhoto != nil, "\(snapshot)")
    XCTAssertTrue(snapshot.showPhotoPreview, "\(snapshot)")
    XCTAssertTrue(snapshot.isStreaming, "\(snapshot)")

    // Dismiss photo and stop streaming
    await MainActor.run {
      viewModel.dismissPhotoPreview()
    }
    snapshot = await makeSnapshot(viewModel)
    XCTAssertFalse(snapshot.showPhotoPreview)
    XCTAssertNil(snapshot.capturedPhoto)

    await viewModel.stopSession()
    try await Task.sleep(nanoseconds: 1_000_000_000)

    snapshot = await makeSnapshot(viewModel)
    XCTAssertFalse(snapshot.isStreaming)
    XCTAssertTrue([.stopped, .waiting].contains(snapshot.streamingStatus))
  }

  private func makeViewModel() async -> StreamSessionViewModel {
    await MainActor.run {
      StreamSessionViewModel(wearables: Wearables.shared)
    }
  }

  private func makeSnapshot(_ viewModel: StreamSessionViewModel) async -> StreamSnapshot {
    await MainActor.run {
      StreamSnapshot(
        streamingStatus: viewModel.streamingStatus,
        isStreaming: viewModel.isStreaming,
        hasReceivedFirstFrame: viewModel.hasReceivedFirstFrame,
        currentVideoFrame: viewModel.currentVideoFrame,
        capturedPhoto: viewModel.capturedPhoto,
        showPhotoPreview: viewModel.showPhotoPreview,
        showError: viewModel.showError,
        errorMessage: viewModel.errorMessage,
        showPhotoCaptureError: viewModel.showPhotoCaptureError,
        isCapturingPhoto: viewModel.isCapturingPhoto,
        hasActiveDevice: viewModel.hasActiveDevice,
        isDeviceSessionReady: viewModel.isDeviceSessionReady
      )
    }
  }

  private func waitForSnapshot(
    _ viewModel: StreamSessionViewModel,
    timeout: TimeInterval,
    until predicate: (StreamSnapshot) -> Bool
  ) async throws -> StreamSnapshot {
    let deadline = Date().addingTimeInterval(timeout)
    var snapshot = await makeSnapshot(viewModel)

    while Date() < deadline {
      if predicate(snapshot) {
        return snapshot
      }
      try await Task.sleep(nanoseconds: 300_000_000)
      snapshot = await makeSnapshot(viewModel)
    }

    return snapshot
  }
}
