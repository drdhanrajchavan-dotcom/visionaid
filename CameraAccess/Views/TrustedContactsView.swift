/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

import PhotosUI
import SwiftUI
import UIKit

struct TrustedContactsView: View {
  @ObservedObject var store: TrustedContactStore
  @Environment(\.dismiss) private var dismiss

  @State private var name = ""
  @State private var consentConfirmed = false
  @State private var selectedPhoto: PhotosPickerItem?
  @State private var selectedImageData: Data?

  var body: some View {
    NavigationStack {
      List {
        Section {
          VStack(alignment: .leading, spacing: 12) {
            Text("Add only people who said yes.")
              .font(.system(size: 18, weight: .semibold))

            Text("Recognition should be used for trusted contacts, with consent, and only to help with names and orientation.")
              .font(.system(size: 14))
              .foregroundColor(.secondary)
              .fixedSize(horizontal: false, vertical: true)

            TextField("Name", text: $name)
              .textInputAutocapitalization(.words)
              .textFieldStyle(.roundedBorder)

            PhotosPicker(selection: $selectedPhoto, matching: .images) {
              HStack {
                if let selectedImageData, let image = UIImage(data: selectedImageData) {
                  Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                  Image(systemName: "photo")
                    .font(.system(size: 20))
                    .frame(width: 48, height: 48)
                    .background(Color.secondary.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Text(selectedImageData == nil ? "Choose photo" : "Change photo")
                Spacer()
                Image(systemName: "chevron.right")
                  .font(.caption)
                  .foregroundColor(.secondary)
              }
            }
            .onChange(of: selectedPhoto) { _, newValue in
              Task {
                selectedImageData = await loadImageData(from: newValue)
              }
            }

            Toggle("Consent confirmed", isOn: $consentConfirmed)

            CustomButton(
              title: "Register contact",
              style: .primary,
              isDisabled: !canSave
            ) {
              store.add(
                name: name,
                imageData: selectedImageData,
                consentNote: "Consent confirmed in companion app"
              )
              resetForm()
            }
          }
          .padding(.vertical, 4)
        }

        Section("Trusted contacts") {
          if store.contacts.isEmpty {
            Text("No trusted contacts yet.")
              .foregroundColor(.secondary)
          } else {
            ForEach(store.contacts) { contact in
              ContactRow(contact: contact)
                .swipeActions {
                  Button("Remove", role: .destructive) {
                    store.remove(contact)
                  }
                }
            }
          }
        }
      }
      .navigationTitle("Trusted Contacts")
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Done") {
            dismiss()
          }
        }
      }
    }
  }

  private var canSave: Bool {
    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && selectedImageData != nil
      && consentConfirmed
  }

  private func resetForm() {
    name = ""
    selectedPhoto = nil
    selectedImageData = nil
    consentConfirmed = false
  }

  private func loadImageData(from item: PhotosPickerItem?) async -> Data? {
    guard let item,
      let data = try? await item.loadTransferable(type: Data.self)
    else {
      return nil
    }

    guard let image = UIImage(data: data),
      let compressed = image.jpegData(compressionQuality: 0.7)
    else {
      return data
    }
    return compressed
  }
}

private struct ContactRow: View {
  let contact: TrustedContact

  var body: some View {
    HStack(spacing: 12) {
      if let data = contact.imageData, let image = UIImage(data: data) {
        Image(uiImage: image)
          .resizable()
          .scaledToFill()
          .frame(width: 52, height: 52)
          .clipShape(RoundedRectangle(cornerRadius: 8))
      } else {
        Image(systemName: "person.crop.square")
          .font(.system(size: 24))
          .frame(width: 52, height: 52)
          .background(Color.secondary.opacity(0.15))
          .clipShape(RoundedRectangle(cornerRadius: 8))
      }

      VStack(alignment: .leading, spacing: 4) {
        Text(contact.name)
          .font(.system(size: 16, weight: .semibold))

        Text(contact.consentNote)
          .font(.system(size: 12))
          .foregroundColor(.secondary)
      }
    }
    .padding(.vertical, 4)
  }
}
