import AppSettings
import ASREngine
import ComposableArchitecture
import Foundation
import OSLog
import SwiftUI
import TranscriptCleanup

private let keyEditorLogger = Logger(
  subsystem: "com.thurstonsand.MiniWhisper", category: "key-editor",
)

// MARK: - KeyMask

enum KeyMask {
  static func prefix(of secret: String) -> String {
    String(secret.prefix(6))
  }

  static func masked(_ prefix: String) -> String {
    prefix + String(repeating: "•", count: 12)
  }
}

// MARK: - KeyEditorFeature

/// Edits, verifies, saves, or removes one app-wide service credential in a sheet hosted by Models.
@Reducer struct KeyEditorFeature {
  // MARK: Internal

  enum VerificationTarget: Equatable {
    case cleanup(CleanupConfiguration)
    case hostedSpeech(HostedASREngine.Configuration)
  }

  @ObservableState struct State: Equatable {
    let credential: Credential
    let usedBy: [String]
    var storedPrefix: String?
    let verificationTarget: VerificationTarget?
    var keyText = ""
    var isChecking = false
    var failureMessage: String?

    var hasStoredKey: Bool {
      storedPrefix != nil
    }

    var canSave: Bool {
      !isChecking && !keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var title: String {
      "\(credential.displayName) key"
    }

    var usedBySummary: String {
      guard !usedBy.isEmpty else {
        return "Not used by any profile."
      }
      return "Used by \(usedBy.formatted(.list(type: .and)))."
    }
  }

  enum Action: Equatable {
    case keyEdited(String)
    case saveTapped
    case removeTapped
    case cancelTapped
    case keyVerified(String)
    case verificationFailed(String)
    case delegate(Delegate)

    // MARK: Internal

    @CasePathable enum Delegate: Equatable {
      case saved(Credential, prefix: String)
      case removed(Credential)
      case cancelled
    }
  }

  @Dependency(\.asrEngine) var asrEngine
  @Dependency(\.cleanup) var cleanupClient
  @Dependency(\.keychain) var keychain

  var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case let .keyEdited(text):
        state.keyText = text
        return .none
      case .saveTapped:
        guard !state.isChecking else {
          return .none
        }
        let secret = state.keyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else {
          state.failureMessage = "Paste your \(state.credential.displayName) key."
          return .none
        }
        state.isChecking = true
        state.failureMessage = nil
        guard let target = state.verificationTarget else {
          return .send(.keyVerified(secret))
        }
        let credential = state.credential
        return .run { send in
          switch target {
          case let .cleanup(configuration):
            switch await cleanupClient.verify(configuration, secret) {
            case .verified:
              await send(.keyVerified(secret))
            case .cancelled:
              return
            case let .failed(failure):
              await send(
                .verificationFailed(
                  Self.cleanupFailureMessage(failure, credential: credential, namesProvider: false),
                ),
              )
            }
          case let .hostedSpeech(configuration):
            do {
              try await asrEngine.verifyHosted(configuration, secret)
              await send(.keyVerified(secret))
            } catch {
              await send(
                .verificationFailed(
                  Self.hostedSpeechFailureMessage(
                    error, credential: credential, namesProvider: false,
                  ),
                ),
              )
            }
          }
        }.cancellable(id: CancelID.verification, cancelInFlight: true)
      case let .keyVerified(secret):
        state.isChecking = false
        do {
          try keychain.store(secret, state.credential)
        } catch {
          keyEditorLogger.error("Key unstorable: \(error.localizedDescription, privacy: .public)")
          state.failureMessage = "Couldn’t store the key in the Keychain."
          return .none
        }
        let credential = state.credential
        let prefix = KeyMask.prefix(of: secret)
        return .send(.delegate(.saved(credential, prefix: prefix)))
      case let .verificationFailed(message):
        state.isChecking = false
        state.failureMessage = message
        return .none
      case .removeTapped:
        guard !state.isChecking, state.hasStoredKey else {
          return .none
        }
        do {
          try keychain.delete(state.credential)
        } catch {
          keyEditorLogger
            .error("Key deletion failed: \(error.localizedDescription, privacy: .public)")
          state.failureMessage = "Couldn’t remove the key from the Keychain."
          return .none
        }
        let credential = state.credential
        return .send(.delegate(.removed(credential)))
      case .cancelTapped:
        return .merge(
          .cancel(id: CancelID.verification),
          .send(.delegate(.cancelled)),
        )
      case .delegate:
        return .none
      }
    }
  }

  static func cleanupFailureMessage(
    _ failure: CleanupFailure, credential: Credential, namesProvider: Bool,
  ) -> String {
    if failure.rejectsKey {
      return namesProvider ? "Invalid \(credential.displayName) key." : "Invalid key."
    }
    switch failure {
    case .unreachable,
         .timedOut:
      return "Couldn’t reach \(credential.displayName)."
    case let .httpStatus(code, message):
      if !namesProvider {
        return message ?? "\(credential.displayName) answered with HTTP \(code)."
      }
      return "Couldn’t check the key with \(credential.displayName)."
    case .degenerateResponse,
         .malformedResponse,
         .localModel,
         .keyUnreadable:
      return "Couldn’t check the key with \(credential.displayName)."
    }
  }

  static func hostedSpeechFailureMessage(
    _ error: Error, credential: Credential, namesProvider: Bool,
  ) -> String {
    if case ASREngineError.credentialRejected = error {
      return namesProvider ? "Invalid \(credential.displayName) key." : "Invalid key."
    }
    if error is URLError {
      return "Couldn’t reach \(credential.displayName)."
    }
    keyEditorLogger.error(
      "Hosted key check failed: \(error.localizedDescription, privacy: .public)",
    )
    return "Couldn’t check the key with \(credential.displayName)."
  }

  // MARK: Private

  private enum CancelID { case verification }
}

// MARK: - KeyEditorSheet

struct KeyEditorSheet: View {
  // MARK: Internal

  let store: StoreOf<KeyEditorFeature>

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(store.usedBySummary)
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      VStack(alignment: .leading, spacing: 6) {
        SecureField(
          store.title,
          text: Binding(
            get: { store.keyText },
            set: { store.send(.keyEdited($0)) },
          ),
          prompt: Text(
            store.storedPrefix.map(KeyMask.masked) ?? store.credential.keyPrompt,
          ),
        )
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
        .disabled(store.isChecking)
        .focused($isFieldFocused)
        .onSubmit { store.send(.saveTapped) }
        .task {
          await Task.yield()
          isFieldFocused = true
        }
        .accessibilityIdentifier(AccessibilityID.keyEditorField)
        .accessibilityLabel(store.title)
        if let failure = store.failureMessage {
          SemanticText(
            failure, identifier: AccessibilityID.keyEditorFailure, label: "Key error",
          )
          .font(.callout)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
        }
        if let url = store.credential.keysURL {
          Link("Get a key from \(store.credential.displayName)", destination: url)
            .font(.callout)
        }
      }
    }
    .padding(20)
    .frame(width: 420)
    .fixedSize(horizontal: false, vertical: true)
    .safeAreaBar(edge: .top) {
      Text(store.title)
        .font(.headline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, 10)
    }
    .safeAreaBar(edge: .bottom) {
      HStack(spacing: 8) {
        if store.hasStoredKey {
          Button("Remove", role: .destructive) {
            store.send(.removeTapped)
          }
          .disabled(store.isChecking)
          .accessibilityIdentifier(AccessibilityID.keyEditorRemove)
        }
        Spacer()
        if store.isChecking {
          ProgressView()
            .controlSize(.small)
          SemanticText(
            "Checking…", identifier: AccessibilityID.keyEditorChecking, label: "Checking",
          )
          .foregroundStyle(.secondary)
        }
        Button("Cancel", role: .cancel) {
          store.send(.cancelTapped)
        }
        .keyboardShortcut(.cancelAction)
        .accessibilityIdentifier(AccessibilityID.keyEditorCancel)
        Button("Save") {
          store.send(.saveTapped)
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .disabled(!store.canSave)
        .accessibilityIdentifier(AccessibilityID.keyEditorSave)
      }
      .padding(.horizontal)
      .padding(.vertical, 10)
    }
  }

  // MARK: Private

  @FocusState private var isFieldFocused: Bool
}
