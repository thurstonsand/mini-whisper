import AppKit
import AppSettings
import ASREngine
import ComposableArchitecture
import ModelLibrary
import SwiftUI
import TranscriptCleanup

// MARK: - ProfilesPane

/// The active profile, whole: the picker that chooses it, what it runs on, and the endpoint facts
/// that can change, read-only until Edit opens them together.
struct ProfilesPane: View {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    Form {
      Section {
        VStack(alignment: .leading, spacing: 16) {
          PickerRow(store: store)
          Divider()
          VStack(alignment: .leading, spacing: 12) {
            Text("Speech recognition").font(.headline)
            speechRows
          }
          Divider()
          VStack(alignment: .leading, spacing: 12) {
            Text("Cleanup").font(.headline)
            cleanupRows
          }
        }
      }

      if profiles.showsTimeout || profiles.hasPromptSurface {
        Section {
          if profiles.showsTimeout {
            TimeoutRow(store: store)
          }
          if profiles.hasPromptSurface {
            InstructionsRow(store: store)
          }
        } footer: {
          if profiles.showsTimeout {
            Text("If cleanup takes too long, the original transcript is delivered.")
          }
        }
      }
    }
    .formStyle(.grouped)
    .focusEffectDisabled()
    .keyboardCursorScroll(store: store, destination: .profiles, cursor: profiles.cursorRow)
    // Whether a field is being typed in decides whether the window's letters are the pane's
    // grammar, and nothing else on screen says which it is.
    .accessibilityPaintState(
      AccessibilityID.profilesEditing, label: "Profiles editing",
      value: profiles.editingField.map { "Editing \($0)" } ?? "Idle",
    )
    // Asked once the Keychain has been read, so the question does not change under the reader.
    .alert(
      retirementTitle,
      isPresented: Binding(
        get: {
          store.selection == .profiles && retirement != nil && profiles.storedKeys != nil
        },
        set: { _ in },
      ),
      presenting: retirement,
    ) { retired in
      switch retired {
      case .haiku:
        Button(hasGoogleKey ? "Switch to Gemini" : "Add a Google Key") {
          store.send(.profiles(.retirementAnswered(.acceptHydrogen)))
        }
        .keyboardShortcut(.defaultAction)
        Button("Keep Claude Haiku") {
          store.send(.profiles(.retirementAnswered(.keepHaiku)))
        }
      case .scribe:
        Button("Download Cohere Transcribe 2") {
          store.send(.profiles(.retirementAnswered(.acceptCohere)))
        }
        .keyboardShortcut(.defaultAction)
        Button("Keep ElevenLabs Scribe") {
          store.send(.profiles(.retirementAnswered(.keepScribe)))
        }
      }
    } message: { retired in
      Text(retirementMessage(for: retired))
    }
  }

  // MARK: Private

  private var retirement: ProfileRetirement? {
    profiles.settings.profiles.retirement
  }

  private var hasGoogleKey: Bool {
    profiles.storedKeys?[Credential(.google)] != nil
  }

  private var retirementTitle: String {
    switch retirement {
    case .haiku:
      "Everyday now cleans up with Gemini"
    case .scribe:
      "Most accurate now runs on this Mac"
    case nil:
      ""
    }
  }

  private var profiles: ProfilesFeature.State {
    store.profiles
  }

  private var profile: Profile {
    profiles.profile
  }

  @ViewBuilder private var speechRows: some View {
    LabeledContent("Engine") {
      HStack {
        if profile.isCustom {
          SettingsPopUpButton(
            options: SpeechEngine.allCases.map { .init(value: $0, title: $0.name) },
            selection: profile.engine,
            activation: profiles.engineActivation,
            isRinged: store.showsProfilesRing(.engine, target: .engine),
            onSelection: { store.send(.profiles(.customEngineSelected($0))) },
          )
          .fixedSize()
          .disabled(profiles.isRecording)
          .accessibilityIdentifier(AccessibilityID.profilesEnginePicker)
          .accessibilityLabel("Engine")
        } else {
          Text(profile.engine.name)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier(AccessibilityID.profilesEngine)
        }
        ForEach(profile.engine.assets, id: \.self) { asset in
          ProfileAssetControl(store: store, asset: asset, row: .engine)
        }
      }
    }
    .modifier(ProfilesFormRow(store: store, row: .engine))
    if let credential = profiles.engineCredential {
      StoredKeyRow(
        store: store, credential: credential, row: .engineKey, target: .engineKey,
        valueID: AccessibilityID.profilesEngineKeyValue,
        buttonID: AccessibilityID.profilesEngineKeyEdit,
      )
      if profiles.showsSpeechConnection {
        SpeechConnectionRows(store: store)
        Text(
          "Other speech endpoints are checked with one second of silence. The provider may charge for it.",
        )
        .font(.callout)
        .foregroundStyle(.secondary)
      } else {
        AdvancedRow(store: store, speech: true)
      }
    }
    if profile.isCustom, profile.engine.supportsBoost {
      BoostsVocabularyRow(store: store)
    }
  }

  @ViewBuilder private var cleanupRows: some View {
    if profile.cleanup == .local {
      LabeledContent("Model") {
        HStack {
          Text("S1-mini")
            .accessibilityIdentifier(AccessibilityID.profilesLocalCleanup)
          ProfileAssetControl(store: store, asset: .s1Mini, row: .localCleanup)
        }
      }
      .modifier(ProfilesFormRow(store: store, row: .localCleanup))
    }
    if profile.isCustom, profiles.isSetUp {
      EnabledRow(store: store)
    }
    if profile.endpointLeg != nil {
      if let editor = profiles.editor {
        EditorRows(store: store, editor: editor)
      } else if profiles.isSetUp {
        RestingRows(store: store).disabled(profile.cleanup == .none)
      } else {
        NotSetUpRows(store: store)
      }
    }
    if profiles.showsReasoning, let leg = profile.endpointLeg {
      ReasoningRow(store: store, leg: leg)
      ExpandedContextRow(store: store)
    }
  }

  private func retirementMessage(for retired: ProfileRetirement) -> String {
    let replaces = profiles.settings.profiles.custom == .defaults
      ? "" : " It replaces what Custom has now."
    switch retired {
    case .haiku:
      let needs = hasGoogleKey ? "" : " It needs a Google key to switch, but"
      let keep = hasGoogleKey ? " You can" : ""
      return "Gemini 4 Hydrogen makes fewer mistakes than Claude Haiku.\(needs)\(keep) keep using "
        + "Haiku by migrating to a Custom profile.\(replaces)"
    case .scribe:
      return "Cohere Transcribe 2 makes about as few mistakes as Scribe, is faster, and keeps "
        + "your audio on this Mac. It’s a 1.4 GB download. You can keep using Scribe by moving it "
        + "to Custom.\(replaces)"
    }
  }
}

// MARK: - PickerRow

/// The picker names the profile and marks anything it still needs.
private struct PickerRow: View {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    LabeledContent("Profile") {
      SettingsPopUpButton(
        options: options, selection: store.profiles.profile.id,
        activation: store.profiles.profileActivation,
        isRinged: store.showsProfilesRing(.profile, target: .profile),
        onSelection: { store.send(.profiles(.profileSelected($0))) },
      )
      .fixedSize()
      .disabled(store.profiles.isRecording)
      .accessibilityIdentifier(AccessibilityID.profilesPicker)
      .accessibilityLabel("Profile")
      .accessibilityValue(summary(store.profiles.profile))
    }
    .modifier(ProfilesFormRow(store: store, row: .profile))
  }

  // MARK: Private

  private var options: [SettingsPopUpButton<ProfileID>.Option] {
    store.profiles.settings.profiles.lineup.map { profile in
      .init(
        value: profile.id, title: profile.name, symbol: profile.symbol,
        status: store.profiles.status(of: profile).option,
      )
    }
  }

  private func summary(_ profile: Profile) -> String {
    switch store.profiles.status(of: profile) {
    case .ready:
      profile.name
    case let .problem(text),
         let .note(text):
      "\(profile.name); \(text)"
    }
  }
}

private extension ProfilesFeature.Status {
  var option: SettingsPopUpButton<ProfileID>.Option.Status? {
    switch self {
    case .ready:
      nil
    case let .problem(text):
      .init(text: text, isProblem: true)
    case let .note(text):
      .init(text: text, isProblem: false)
    }
  }
}

// MARK: - ProfileAssetControl

private struct ProfileAssetControl: View {
  let store: StoreOf<SettingsWindowFeature>
  let asset: ModelAsset
  let row: ProfilesFeature.Row

  var body: some View {
    switch store.profiles.assets[asset] {
    case let .downloading(fraction):
      ProgressView(value: fraction)
        .frame(width: 100)
        .accessibilityLabel("Downloading \(asset.name)")
    case .missing,
         .failed:
      Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
      Button(asset == .gate ? "Download Speech Gate" : "Download") {
        store.send(.profiles(.downloadTapped(asset)))
      }
      .focusRing(store.showsProfilesRing(row, target: .download(asset)))
      .accessibilityIdentifier("miniwhisper.profiles.\(asset.rawValue).download")
    case .installed,
         nil:
      EmptyView()
    }
  }
}

// MARK: - RestingRows

/// The endpoint as it is saved. Every value is read-only, and every button opens the same editor
/// with its own field focused.
private struct RestingRows: View {
  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    if let leg = store.profiles.profile.endpointLeg {
      if !store.profiles.profile.isCustom, let credential = leg.credential {
        StoredKeyRow(
          store: store, credential: credential, row: .apiKey, target: .apiKey,
          valueID: AccessibilityID.profilesApiKeyValue,
          buttonID: AccessibilityID.profilesApiKeyEdit,
        )
      }
      ConnectionRows(store: store) {
        ValueRow(
          store: store, field: .endpoint, label: "Address",
          value: EndpointAddress.display(leg.endpoint), edit: "Edit",
          isOverridden: store.profiles.profile.isEndpointOverridden,
        )
        if store.profiles.profile.isCustom, let credential = leg.credential {
          StoredKeyRow(
            store: store, credential: credential, row: .apiKey, target: .apiKey,
            valueID: AccessibilityID.profilesApiKeyValue,
            buttonID: AccessibilityID.profilesApiKeyEdit,
          )
        }
        ValueRow(
          store: store, field: .model, label: "Model", value: leg.model ?? "", edit: "Edit",
          isOverridden: store.profiles.profile.isModelOverridden,
        )
      }
    }
  }
}

// MARK: - ConnectionRows

/// Factory profiles already know their endpoint and model; Custom asks for both up front.
private struct ConnectionRows<Content: View>: View {
  let store: StoreOf<SettingsWindowFeature>
  @ViewBuilder let content: Content

  var body: some View {
    if store.profiles.showsCleanupConnection {
      content
    } else {
      AdvancedRow(store: store, speech: false)
    }
  }
}

// MARK: - AdvancedRow

private struct AdvancedRow: View {
  let store: StoreOf<SettingsWindowFeature>
  let speech: Bool

  var body: some View {
    HStack {
      Spacer()
      Button("Advanced") {
        store.send(.profiles(speech ? .speechAdvancedRevealed : .advancedRevealed))
      }
      .buttonStyle(.bordered)
      .accessibilityIdentifier(speech ? "miniwhisper.profiles.speech-advanced" : AccessibilityID
        .profilesAdvanced)
      .focusRing(store.showsProfilesRing(
        speech ? .speechAdvanced : .advanced,
        target: speech ? .speechAdvanced : .advanced,
      ))
    }
    .accessibilityElement(children: .contain)
    .modifier(ProfilesFormRow(store: store, row: speech ? .speechAdvanced : .advanced))
  }
}

// MARK: - SpeechConnectionRows

private struct SpeechConnectionRows: View {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    if let editor = store.profiles.editor {
      field(.engineEndpoint, row: .engineEndpoint, label: "Speech URL",
            value: editor.engineEndpointText, editor: editor)
      {
        store.send(.profiles(.engineEndpointEdited($0)))
      }
      field(.engineModel, row: .engineModel, label: "Speech model",
            value: editor.engineModel, editor: editor)
      {
        store.send(.profiles(.engineModelEdited($0)))
      }
    } else {
      ValueRow(store: store, field: .engineEndpoint, label: "Speech URL",
               value: store.profiles.settings.profiles.scribeConfiguration.endpoint.absoluteString,
               edit: "Edit",
               isOverridden: store.profiles.settings.profiles.custom.speech?.endpoint != nil)
      ValueRow(store: store, field: .engineModel, label: "Speech model",
               value: store.profiles.settings.profiles.scribeConfiguration.model,
               edit: "Edit",
               isOverridden: store.profiles.settings.profiles.custom.speech?.model != nil)
    }
  }

  // MARK: Private

  private func field(_ field: ProfilesFeature.Field, row: ProfilesFeature.Row, label: String,
                     value: String, editor: ProfilesFeature.Editor,
                     onChange: @escaping (String) -> Void) -> some View
  {
    LabeledContent(label) {
      VStack(alignment: .leading, spacing: 4) {
        ProfilesTextField(
          value: value, prompt: "", identifier: AccessibilityID.profilesField(field), label: label,
          focus: .init(request: editor.focusRequest, isRequested: editor.focus == field),
          isRinged: store.showsProfilesRing(row, target: .field(field)),
          onChange: onChange,
          onFocusChange: { store.send(.profiles(.fieldFocusChanged(row, $0))) },
        )
        FailureLine(editor: editor, field: field)
      }
    }
    .disabled(editor.isChecking)
    .modifier(ProfilesFormRow(store: store, row: row))
  }
}

// MARK: - StoredKeyRow

/// Read-only key summary pointing to Models, where app-wide service keys are edited.
private struct StoredKeyRow: View {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>
  let credential: Credential
  let row: ProfilesFeature.Row
  let target: ProfilesFeature.Target
  let valueID: String
  let buttonID: String

  var body: some View {
    let label = keyLabel(credential)
    let isStored = store.profiles.storedKeys?[credential] != nil
    let isRejected = store.profiles.health.rejectedKeys.contains(credential)
    let isMissingRequired = !credential.isKeyOptional && store.profiles
      .storedKeys != nil && !isStored
    let isProblem = isRejected || isMissingRequired
    let actionTitle = isStored ? "Edit in Models…" : "Add in Models…"
    LabeledContent(label) {
      HStack(spacing: 8) {
        if isProblem {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .accessibilityHidden(true)
        }
        SemanticText(value, identifier: valueID, label: label)
          .foregroundStyle(isProblem ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
          .lineLimit(1)
          .truncationMode(.middle)
        Button(actionTitle) {
          store.send(.profiles(.keyTapped(credential)))
        }
        .focusRing(store.showsProfilesRing(row, target: target))
        .accessibilityIdentifier(buttonID)
        .accessibilityLabel("\(actionTitle) \(label)")
      }
    }
    .modifier(ProfilesFormRow(store: store, row: row))
    if isRejected {
      Text("\(credential.displayName) rejected this key.")
        .font(.callout)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier(AccessibilityID.profilesKeyRejection)
    }
  }

  // MARK: Private

  private var value: String {
    guard let prefix = store.profiles.storedKeys?[credential] else {
      return store.profiles.storedKeys == nil ? "" : "None"
    }
    return KeyMask.masked(prefix)
  }
}

// MARK: - ValueRow

/// A saved value, the button that changes it, and, only while it differs from the factory's, the
/// icon that puts it back. The icon sits after the button so Edit never moves.
private struct ValueRow: View {
  let store: StoreOf<SettingsWindowFeature>
  let field: ProfilesFeature.Field
  let label: String
  let value: String
  let edit: String
  let isOverridden: Bool

  var body: some View {
    let row = store.profiles.row(for: field)
    LabeledContent(label) {
      HStack(spacing: 8) {
        SemanticText(value, identifier: AccessibilityID.profilesValue(field), label: label)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
        Button(edit) { store.send(.profiles(.editTapped(field))) }
          .focusRing(store.showsProfilesRing(row, target: .edit(field)))
          .accessibilityIdentifier(AccessibilityID.profilesEdit(field))
          .accessibilityLabel("\(edit) \(label)")
        if isOverridden {
          Button {
            store.send(.profiles(.resetTapped(field)))
          } label: {
            Image(systemName: "arrow.counterclockwise")
          }
          .buttonStyle(.borderless)
          .help("Reset to Default")
          .focusRing(store.showsProfilesRing(row, target: .reset(field)))
          .accessibilityIdentifier(AccessibilityID.profilesReset(field))
          .accessibilityLabel("Reset to Default")
        }
      }
    }
    .modifier(ProfilesFormRow(store: store, row: row))
  }
}

// MARK: - NotSetUpRows

/// Custom before its first Save: nothing to show, and one way to start.
private struct NotSetUpRows: View {
  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    // Labelled, because a form row holding nothing but a button is made that button, frame and
    // all, and the click lands in the middle of the row.
    LabeledContent("Clean up transcripts") {
      Button("Set Up…") { store.send(.profiles(.editTapped(.endpoint))) }
        .focusRing(store.showsProfilesRing(.actions, target: .setUp))
        .accessibilityIdentifier(AccessibilityID.profilesSetUp)
    }
    .modifier(ProfilesFormRow(store: store, row: .actions))
  }
}

// MARK: - EditorRows

/// Save proves the whole draft, including any factory overrides hidden under Advanced.
/// While the check runs the fields hold still; Cancel stays live to stop it.
private struct EditorRows: View {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>
  let editor: ProfilesFeature.Editor

  var body: some View {
    Group {
      if !store.profiles.profile.isCustom, let credential = store.profiles.credential {
        StoredKeyRow(
          store: store, credential: credential, row: .apiKey, target: .apiKey,
          valueID: "miniwhisper.profiles.apiKey.value",
          buttonID: "miniwhisper.profiles.apiKey.edit",
        )
      }
      ConnectionRows(store: store) {
        LabeledContent("Address") {
          VStack(alignment: .leading, spacing: 4) {
            ProfilesTextField(
              value: editor.endpointText, prompt: "https://gateway.example/v1",
              identifier: AccessibilityID.profilesField(.endpoint), label: "Address",
              focus: focus(.endpoint),
              isRinged: store.showsProfilesRing(.endpoint, target: .field(.endpoint)),
              onChange: { store.send(.profiles(.endpointEdited($0))) },
              onFocusChange: { store.send(.profiles(.fieldFocusChanged(.endpoint, $0))) },
            )
            FailureLine(editor: editor, field: .endpoint)
          }
        }
        .modifier(ProfilesFormRow(store: store, row: .endpoint))
        ModelRow(store: store, editor: editor)
        if editor.modelChoice == .custom {
          LabeledContent("Model ID") {
            VStack(alignment: .leading, spacing: 4) {
              ProfilesTextField(
                value: editor.customModel, prompt: "gpt-oss-120b",
                identifier: AccessibilityID.profilesCustomModel, label: "Model ID",
                focus: focus(.model),
                isRinged: store.showsProfilesRing(.customModel, target: .customModel),
                onChange: { store.send(.profiles(.customModelEdited($0))) },
                onFocusChange: { store.send(.profiles(.fieldFocusChanged(.customModel, $0))) },
              )
              FailureLine(editor: editor, field: .model)
            }
          }
          .modifier(ProfilesFormRow(store: store, row: .customModel))
        }
      }
    }
    .disabled(editor.isChecking)
    ActionsRow(store: store, editor: editor)
  }

  // MARK: Private

  private func focus(_ field: ProfilesFeature.Field) -> ProfilesTextField.Focus {
    .init(request: editor.focusRequest, isRequested: editor.focus == field)
  }
}

// MARK: - ModelRow

/// Listing is best effort: plenty of gateways never implement `/v1/models`, so a failed listing
/// says so beside a Custom field that is already open, rather than leaving an empty menu that
/// reads as "you may not enter a model".
private struct ModelRow: View {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>
  let editor: ProfilesFeature.Editor

  var body: some View {
    LabeledContent("Model") {
      VStack(alignment: .trailing, spacing: 4) {
        HStack(spacing: 8) {
          if let caption {
            SemanticText(
              caption, identifier: AccessibilityID.profilesModelListing, label: "Model listing",
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
          }
          SettingsPopUpButton(
            options: options, selection: editor.modelChoice,
            activation: store.profiles.modelActivation,
            isRinged: store.showsProfilesRing(.model, target: .field(.model)),
            onSelection: { store.send(.profiles(.modelSelected($0))) },
          )
          .fixedSize()
          .accessibilityIdentifier(AccessibilityID.profilesModel)
          .accessibilityLabel("Model")
          Button("Load Models") { store.send(.profiles(.loadModelsTapped)) }
            .disabled(editor.listing == .loading)
            .focusRing(store.showsProfilesRing(.model, target: .loadModels))
            .accessibilityIdentifier(AccessibilityID.profilesLoadModels)
        }
        if editor.modelChoice != .custom {
          FailureLine(editor: editor, field: .model)
        }
      }
    }
    .modifier(ProfilesFormRow(store: store, row: .model))
  }

  // MARK: Private

  private var caption: String? {
    switch editor.listing {
    case .loading:
      "Loading…"
    case let .unavailable(reason):
      reason
    case .loaded,
         .notLoaded:
      nil
    }
  }

  private var options: [SettingsPopUpButton<ProfilesFeature.ModelChoice>.Option] {
    editor.listedModels.map { .init(value: .listed($0), title: $0) }
      + [.init(value: .custom, title: "Custom…")]
  }
}

// MARK: - ActionsRow

private struct ActionsRow: View {
  let store: StoreOf<SettingsWindowFeature>
  let editor: ProfilesFeature.Editor

  var body: some View {
    HStack(spacing: 8) {
      Spacer()
      if editor.isChecking {
        ProgressView()
          .controlSize(.small)
        SemanticText(
          "Checking…", identifier: AccessibilityID.profilesChecking, label: "Checking",
        )
        .foregroundStyle(.secondary)
      }
      Button("Cancel") { store.send(.profiles(.cancelTapped)) }
        .focusRing(store.showsProfilesRing(.actions, target: .cancel))
        .accessibilityIdentifier(AccessibilityID.profilesCancel)
      Button("Save") { store.send(.profiles(.saveTapped)) }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .disabled(editor.isChecking)
        .focusRing(store.showsProfilesRing(.actions, target: .save))
        .accessibilityIdentifier(AccessibilityID.profilesSave)
    }
    .modifier(ProfilesFormRow(store: store, row: .actions))
  }
}

// MARK: - FailureLine

/// What Save could not prove, under the one field it blames.
private struct FailureLine: View {
  let editor: ProfilesFeature.Editor
  let field: ProfilesFeature.Field

  var body: some View {
    if let failure = editor.failure, failure.field == field {
      SemanticText(failure.message, identifier: AccessibilityID.profilesFailure, label: "Failure")
        .font(.callout)
        .foregroundStyle(.red)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

// MARK: - EnabledRow

private struct EnabledRow: View {
  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    let showsRing = store.showsProfilesRing(.enabled, target: .enabled)
    LabeledContent("Clean up transcripts") {
      SettingsSwitch(
        isOn: store.profiles.settings.profiles.custom.cleanupEnabled, label: "Clean up transcripts",
        identifier: AccessibilityID.profilesEnabled,
        onChange: { store.send(.profiles(.enabledToggled($0))) },
      )
      .focusRing(showsRing)
    }
    .modifier(ProfilesFormRow(store: store, row: .enabled))
    .accessibilityPaintState(
      AccessibilityID.profilesEnabledRing, label: "Clean up transcripts ring",
      value: showsRing ? "Ring on" : "Ring off",
    )
  }
}

// MARK: - BoostsVocabularyRow

/// With cleanup off the sidecar is the only way the dictionary reaches the transcript, so it says
/// nothing; with cleanup on, the model already reads the dictionary and the sidecar mostly adds
/// traps, which is worth one quiet line.
private struct BoostsVocabularyRow: View {
  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    let custom = store.profiles.settings.profiles.custom
    let isScribe = store.profiles.profile.engine == .scribe
    LabeledContent {
      SettingsSwitch(
        isOn: custom.boostsVocabulary, label: "Boost vocabulary",
        identifier: AccessibilityID.profilesBoostsVocabulary,
        onChange: { store.send(.profiles(.boostsVocabularyToggled($0))) },
      )
      .focusRing(store.showsProfilesRing(.boostsVocabulary, target: .boostsVocabulary))
    } label: {
      Text("Boost vocabulary")
      if !isScribe, custom.boostsVocabulary, store.profiles.profile.cleanup != .none {
        Label(
          "Cleanup usually handles your dictionary better without this.",
          systemImage: "exclamationmark.triangle",
        )
        .accessibilityIdentifier(AccessibilityID.profilesBoostWarning)
      } else {
        Text(
          isScribe
            ? "Sends your dictionary to Scribe as key terms."
            : "Biases recognition toward your dictionary.",
        )
      }
    }
    .modifier(ProfilesFormRow(store: store, row: .boostsVocabulary))
  }
}

// MARK: - TimeoutRow

private struct TimeoutRow: View {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    LabeledContent("Cleanup timeout") {
      SettingsPopUpButton(
        options: options, selection: store.profiles.timeout,
        activation: store.profiles.timeoutActivation,
        isRinged: store.showsProfilesRing(.timeout, target: .timeout),
        onSelection: { store.send(.profiles(.timeoutSelected($0))) },
      )
      .fixedSize()
      .accessibilityIdentifier(AccessibilityID.profilesTimeout)
      .accessibilityLabel("Cleanup timeout")
    }
    .modifier(ProfilesFormRow(store: store, row: .timeout))
  }

  // MARK: Private

  private var options: [SettingsPopUpButton<TimeInterval>.Option] {
    ProfilesFeature.State.timeoutPresets.map {
      .init(value: $0, title: "\(Int($0)) seconds")
    }
  }
}

// MARK: - ReasoningRow

/// Written straight through, like the timeout. Which levels a model accepts is the endpoint's
/// call, and one it refuses fails that dictation's cleanup the way any rejected request does.
private struct ReasoningRow: View {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>
  let leg: EndpointLeg

  var body: some View {
    LabeledContent("Reasoning") {
      SettingsPopUpButton(
        options: options, selection: leg.reasoningEffort,
        activation: store.profiles.reasoningActivation,
        isRinged: store.showsProfilesRing(.reasoning, target: .reasoning),
        onSelection: { store.send(.profiles(.reasoningSelected($0))) },
      )
      .fixedSize()
      .accessibilityIdentifier(AccessibilityID.profilesReasoning)
      .accessibilityLabel("Reasoning")
    }
    .modifier(ProfilesFormRow(store: store, row: .reasoning))
  }

  // MARK: Private

  private var options: [SettingsPopUpButton<ReasoningEffort>.Option] {
    ReasoningEffort.levels(for: leg.endpoint).map { .init(value: $0, title: $0.title) }
  }
}

// MARK: - InstructionsRow

private struct InstructionsRow: View {
  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    // A growing text field rather than a `TextEditor`: only a real prompt sits exactly where the
    // cursor does, and `TextEditor` has none. Stacked rather than a `LabeledContent`, which sizes
    // the field to its text and right-aligns it, so every keystroke resized the box until the
    // first wrap flipped the row into this layout anyway.
    VStack(alignment: .leading) {
      Text("Additional instructions")
      ProfilesTextField(
        value: store.profiles.instructions, prompt: "",
        identifier: AccessibilityID.profilesInstructions, label: "Additional instructions",
        focus: .init(
          request: store.profiles.instructionsActivation, isRequested: true,
          claimsOnAppear: false,
        ),
        reservedLines: 3,
        isRinged: store.showsProfilesRing(.instructions, target: .instructions),
        onChange: { store.send(.profiles(.instructionsEdited($0))) },
        onFocusChange: { store.send(.profiles(.fieldFocusChanged(.instructions, $0))) },
      )
      .multilineTextAlignment(.leading)
    }
    .modifier(ProfilesFormRow(store: store, row: .instructions))
  }
}

// MARK: - ExpandedContextRow

/// Text is one mode for every way the screen can be read as text: which source answers is the
/// target's business, so the row says what leaves the Mac rather than how it was read.
private struct ExpandedContextRow: View {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    LabeledContent {
      HStack(spacing: 8) {
        if !store.profiles.hasScreenRecording {
          Button("Allow Screen Recording…") {
            store.send(.profiles(.grantScreenRecordingTapped))
          }
          .focusRing(store.showsProfilesRing(.expandedContext, target: .grantScreenRecording))
          .accessibilityIdentifier(AccessibilityID.profilesGrantScreenRecording)
        }
        SettingsPopUpButton(
          options: options,
          selection: store.profiles.screenContextMode,
          activation: store.profiles.screenContextActivation,
          isRinged: store.showsProfilesRing(.expandedContext, target: .expandedContext),
          onSelection: { store.send(.profiles(.screenContextSelected($0))) },
        )
        .fixedSize()
        .accessibilityIdentifier(AccessibilityID.profilesExpandedContext)
        .accessibilityLabel("Expanded context")
      }
    } label: {
      HStack(spacing: 4) {
        Text("Expanded context")
        Button {
          store.send(.profiles(.screenContextInfoPresented(true)))
        } label: {
          Image(systemName: "info.circle")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .focusRing(store.showsProfilesRing(.expandedContext, target: .screenContextInfo))
        .accessibilityIdentifier(AccessibilityID.profilesExpandedContextInfo)
        .accessibilityLabel("About Expanded context")
        .popover(
          isPresented: Binding(
            get: { store.profiles.isScreenContextInfoPresented },
            set: { store.send(.profiles(.screenContextInfoPresented($0))) },
          ),
          arrowEdge: .bottom,
        ) {
          ScreenContextInfo()
        }
      }
    }
    .onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification),
    ) { _ in
      guard store.selection == .profiles else {
        return
      }
      store.send(.profiles(.screenRecordingRefreshed))
    }
    .modifier(ProfilesFormRow(store: store, row: .expandedContext))
  }

  // MARK: Private

  /// Every mode but Off waits on the grant. Text could read the pane and the Accessibility tree
  /// without it, but a mode that works on some windows and not others is harder to trust than
  /// one that asks once.
  private var options: [SettingsPopUpButton<ScreenContextMode>.Option] {
    let granted = store.profiles.hasScreenRecording
    return ScreenContextMode.allCases.map { mode in
      let needsGrant = mode != .off && !granted
      return .init(
        value: mode, title: mode == .profileDefault ? "\(mode.title) (default)" : mode.title,
        status: needsGrant ? .init(text: "Needs Screen Recording", isProblem: true) : nil,
        isEnabled: !needsGrant,
      )
    }
  }
}

// MARK: - ScreenContextInfo

private struct ScreenContextInfo: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(
        "Send what is on the screen to the cleanup model, alongside the transcript. Adds more context for it when making spelling decisions.",
      )
      Text("**Text** takes a screenshot of the window and extracts the text with OCR.")
      Text(
        "**Screenshot** simply sends a screenshot of the window to the model directly. The chosen model must be able to read images.",
      )
      Text("When enabled, a screenshot is included with the transcript in the history.")
        .foregroundStyle(.secondary)
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(width: 320, alignment: .leading)
    .padding()
  }
}

// MARK: - ProfilesTextField

/// A field the editor owns while it is being typed in. Round-tripping every keystroke through the
/// store re-renders the field mid-edit and drops characters under fast input, so the store is told
/// what was typed and only speaks back when it changes the value itself — Save conforming an
/// address, or a listing discovering where the API lives.
private struct ProfilesTextField: View {
  // MARK: Internal

  /// A field takes the keys when the store asks for it by name, or when it is built already
  /// asked for: the press that opened the editor landed before this view existed to hear it.
  struct Focus {
    let request: Int
    let isRequested: Bool
    var claimsOnAppear = true
  }

  let value: String
  let prompt: String
  let identifier: String
  let label: String
  let focus: Focus
  /// A multiline field grows vertically, reserving this many lines and scrolling past them.
  var reservedLines: Int?
  let isRinged: Bool
  let onChange: (String) -> Void
  let onFocusChange: (Bool) -> Void

  var body: some View {
    field
      .labelsHidden()
      .textFieldStyle(.roundedBorder)
      .focused($isFocused)
      // The yield puts the assignment after AppKit has chosen its own first responder; without
      // it the field is not yet built and the assignment lands nowhere.
      .task {
        guard focus.claimsOnAppear, focus.isRequested else {
          return
        }
        await Task.yield()
        isFocused = true
      }
      .focusRing(isRinged)
      .accessibilityIdentifier(identifier)
      .accessibilityLabel(label)
      .onAppear { text = value }
      // A field handed its own stored value is not the user typing.
      .onChange(of: text) { _, edited in
        guard edited != value else {
          return
        }
        onChange(edited)
      }
      .onChange(of: value) { _, stored in
        if stored != text {
          text = stored
        }
      }
      .onChange(of: focus.request) {
        if focus.isRequested {
          isFocused = true
        }
      }
      .onChange(of: isFocused) { _, focused in onFocusChange(focused) }
      // Escape leaves the field rather than beeping at a window whose grammar it interrupted.
      .onExitCommand { isFocused = false }
  }

  // MARK: Private

  @State private var text = ""
  @FocusState private var isFocused: Bool

  @ViewBuilder private var field: some View {
    let field = TextField(
      "", text: $text, prompt: Text(prompt), axis: reservedLines == nil ? .horizontal : .vertical,
    )
    if let reservedLines {
      field
        .lineLimit(reservedLines, reservesSpace: true)
        // Return still ends the edit. ⇧↩ asks the field editor itself for a literal newline, so
        // it lands at the caret like any typed character rather than being spliced into `text`.
        .onKeyPress(.return, phases: .down) { press in
          guard press.modifiers == .shift else {
            return .ignored
          }
          NSApp.sendAction(
            #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil,
          )
          return .handled
        }
    } else {
      field
    }
  }
}

// MARK: - ProfilesFormRow

/// The pane's half of the cursor grammar: the accent bar for the row the cursor stands on, and a
/// hover that moves it, exactly as the Settings pane paints its own rows.
private struct ProfilesFormRow: ViewModifier {
  let store: StoreOf<SettingsWindowFeature>
  let row: ProfilesFeature.Row

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .leading) {
        Capsule()
          .fill(Color.accentColor)
          .frame(width: 3)
          .padding(.vertical, 4)
          .offset(x: -10)
          .opacity(store.showsProfilesBar(row) ? 1 : 0)
          .animation(.easeOut(duration: 0.12), value: store.showsProfilesBar(row))
      }
      .contentShape(.rect)
      .id(row)
      .windowPointerMovement(store: store) {
        store.send(.profiles(.cursorHovered(row)))
      }
      .accessibilityPaintState(
        AccessibilityID.profilesRowState(row), label: "\(row) highlight",
        value: store.showsProfilesBar(row) ? "Bar on" : "Bar off",
      )
  }
}

/// A known service's key is named for who issued it; a custom host's is "API key".
private func keyLabel(_ credential: Credential) -> String {
  credential.provider.map { "\($0.displayName) key" } ?? "API key"
}
