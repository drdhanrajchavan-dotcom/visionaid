/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

//
// DebugMenuView.swift
//
// Debug-only overlay that provides access to mock device functionality during development.
// This view demonstrates how to integrate mock devices for testing DAT SDK features
// without requiring physical Meta wearable devices.
//

#if DEBUG

import SwiftUI

struct DebugMenuView: View {
  @ObservedObject var debugMenuViewModel: DebugMenuViewModel

  var body: some View {
    HStack {
      Spacer()
      VStack {
        Spacer()
        Button(action: {
          debugMenuViewModel.showDebugMenu = true
        }) {
          Image(systemName: "ladybug.fill")
            .foregroundColor(.white)
            .padding()
            .background(.secondary)
            .clipShape(Circle())
            .shadow(radius: 4)
        }.accessibilityIdentifier("debug_menu_button")
        Spacer()
      }
      .padding(.trailing)
    }
  }
}

struct DebugMenuSheetView: View {
  @ObservedObject var debugMenuViewModel: DebugMenuViewModel

  var body: some View {
    NavigationView {
      ScrollView {
        VStack(spacing: 12) {
          CardView {
            VStack(alignment: .leading, spacing: 10) {
              Text("Narration Backend")
                .font(.headline)
                .fontWeight(.bold)

              Text("Choose which scene narration path the social-awareness layer uses during development.")
                .font(.caption)
                .foregroundColor(.secondary)

              Picker("Narration Backend", selection: $debugMenuViewModel.narrationBackend) {
                ForEach(NarrationBackend.allCases) { backend in
                  Text(backend.title).tag(backend)
                }
              }
              .pickerStyle(.segmented)

              Divider()

              Text(debugMenuViewModel.gemmaLoadState.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondary)

              Button {
                debugMenuViewModel.preloadGemma()
              } label: {
                Label("Preload Gemma", systemImage: "arrow.down.circle")
                  .font(.system(size: 14, weight: .semibold))
                  .frame(maxWidth: .infinity)
              }
              .buttonStyle(.borderedProminent)
              .disabled(debugMenuViewModel.narrationBackend != .gemma)
            }
            .padding(12)
          }

          MockDeviceKitView(viewModel: debugMenuViewModel.mockDeviceKitViewModel)
            .frame(minHeight: 480)
        }
        .padding()
      }
      .background(Color(.systemGroupedBackground))
      .navigationTitle("Debug Menu")
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Done") {
            debugMenuViewModel.showDebugMenu = false
          }
        }
      }
    }
  }
}

#endif
