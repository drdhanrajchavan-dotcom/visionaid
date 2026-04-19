/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

import SwiftUI

struct SocialAwarenessOverlayView: View {
  @ObservedObject var viewModel: SocialAwarenessViewModel

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        StatusPill(
          title: viewModel.isConversationActive ? "Voice nearby" : "Quiet moment",
          systemImage: viewModel.isConversationActive ? "waveform" : "ear"
        )

        StatusPill(
          title: viewModel.isSpeaking ? "Speaking" : "Low volume",
          systemImage: viewModel.isSpeaking ? "speaker.wave.2.fill" : "speaker.wave.1"
        )

        Spacer()

        Button {
          viewModel.showContactsSheet = true
        } label: {
          Label("Contacts", systemImage: "person.crop.circle.badge.checkmark")
            .labelStyle(.iconOnly)
            .font(.system(size: 17, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 40, height: 40)
            .background(Color.black.opacity(0.55))
            .clipShape(Circle())
        }
        .accessibilityLabel("Trusted contacts")
      }

      if viewModel.showsGemmaStatus {
        Text(viewModel.gemmaStatusText)
          .font(.system(size: 12, weight: .semibold))
          .foregroundColor(.white)
          .padding(.horizontal, 10)
          .frame(height: 32)
          .background(Color.black.opacity(0.58))
          .cornerRadius(8)
      }

      AwarenessCard(message: viewModel.currentMessage)

      if !viewModel.transcript.isEmpty || viewModel.isListeningForQuery {
        Text(viewModel.transcript.isEmpty ? "Listening..." : viewModel.transcript)
          .font(.system(size: 14, weight: .medium))
          .foregroundColor(.white)
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.black.opacity(0.55))
          .cornerRadius(10)
      }

      if let inputError = viewModel.inputError {
        Text(inputError)
          .font(.system(size: 13))
          .foregroundColor(.yellow)
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.black.opacity(0.55))
          .cornerRadius(10)
      }

      HStack(spacing: 8) {
        TextField("Ask about the scene", text: $viewModel.typedQuestion)
          .textInputAutocapitalization(.sentences)
          .submitLabel(.send)
          .onSubmit {
            viewModel.submitTypedQuestion()
          }
          .font(.system(size: 15))
          .padding(.horizontal, 12)
          .frame(height: 46)
          .background(Color.white.opacity(0.92))
          .cornerRadius(10)

        Button {
          viewModel.submitTypedQuestion()
        } label: {
          Image(systemName: "arrow.up")
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(.black)
            .frame(width: 46, height: 46)
            .background(Color.white)
            .clipShape(Circle())
        }
        .accessibilityLabel("Ask typed question")
      }

      HStack(spacing: 8) {
        OverlayButton(
          title: viewModel.isListeningForQuery ? "Use query" : "Voice query",
          systemImage: viewModel.isListeningForQuery ? "checkmark" : "mic.fill"
        ) {
          viewModel.toggleVoiceQuery()
        }
        .accessibilityIdentifier("voice_query_button")

        OverlayButton(title: "Scan now", systemImage: "viewfinder") {
          viewModel.refreshNow()
        }

        OverlayButton(title: "Repeat", systemImage: "speaker.wave.2.fill") {
          viewModel.repeatLast()
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 16)
    .sheet(isPresented: $viewModel.showContactsSheet) {
      TrustedContactsView(store: viewModel.contactStore)
    }
  }
}

private struct AwarenessCard: View {
  let message: AwarenessMessage

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Circle()
          .fill(message.priority.tint)
          .frame(width: 8, height: 8)

        Text(message.priority.label)
          .font(.system(size: 12, weight: .bold))
          .textCase(.uppercase)
          .foregroundColor(.white.opacity(0.82))

        Spacer()
      }

      Text(message.text)
        .font(.system(size: 17, weight: .semibold))
        .foregroundColor(.white)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.black.opacity(0.62))
    .cornerRadius(10)
  }
}

private struct StatusPill: View {
  let title: String
  let systemImage: String

  var body: some View {
    Label(title, systemImage: systemImage)
      .font(.system(size: 12, weight: .semibold))
      .foregroundColor(.white)
      .padding(.horizontal, 10)
      .frame(height: 34)
      .background(Color.black.opacity(0.55))
      .cornerRadius(17)
  }
}

private struct OverlayButton: View {
  let title: String
  let systemImage: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label(title, systemImage: systemImage)
        .font(.system(size: 13, weight: .semibold))
        .foregroundColor(.white)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(Color.black.opacity(0.58))
        .cornerRadius(10)
    }
  }
}
