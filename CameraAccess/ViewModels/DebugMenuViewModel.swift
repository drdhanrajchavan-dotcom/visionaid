/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

//
// DebugMenuViewModel.swift
//
// Debug-only view model that provides access to mock devices for development and testing.
// This enables developers to test DAT SDK streaming functionality without physical Meta
// wearable devices. Mock devices simulate the behavior of real devices, allowing for
// comprehensive testing of streaming, photo capture, and error handling workflows.
//

#if DEBUG

import Combine
import MWDATMockDevice
import SwiftUI

@MainActor
class DebugMenuViewModel: ObservableObject {
  @Published public var showDebugMenu: Bool
  @Published public var mockDeviceKitViewModel: MockDeviceKitView.ViewModel
  @Published public var narrationBackend: NarrationBackend {
    didSet {
      narrationSettings.selectedBackend = narrationBackend
    }
  }
  @Published private(set) var gemmaLoadState: GemmaNarrationClient.LoadState

  private let gemmaNarrationClient: GemmaNarrationClient
  private let narrationSettings: DebugNarrationSettings
  private var cancellables: Set<AnyCancellable> = []

  init(mockDeviceKit: MockDeviceKitInterface) {
    self.narrationSettings = .shared
    self.gemmaNarrationClient = .shared
    self.mockDeviceKitViewModel = MockDeviceKitView.ViewModel(mockDeviceKit: mockDeviceKit)
    self.narrationBackend = narrationSettings.selectedBackend
    self.gemmaLoadState = gemmaNarrationClient.loadState
    self.showDebugMenu = false

    NotificationCenter.default.publisher(for: .gemmaLoadStateDidChange, object: gemmaNarrationClient)
      .sink { [weak self] _ in
        guard let self else { return }
        self.gemmaLoadState = self.gemmaNarrationClient.loadState
      }
      .store(in: &cancellables)
  }

  func preloadGemma() {
    Task { [weak self] in
      guard let self else { return }
      do {
        try await self.gemmaNarrationClient.preload()
      } catch {
        await MainActor.run {
          self.gemmaLoadState = .failed(error.localizedDescription)
        }
      }
    }
  }
}

#endif
