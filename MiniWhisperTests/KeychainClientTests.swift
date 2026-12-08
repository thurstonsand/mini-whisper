import AppSettings
import Foundation
@testable import MiniWhisper
import Security
import Testing

// MARK: - KeychainClientTests

/// The only test that writes to the real Keychain. A unique service keeps parallel runs isolated
/// from each other and from every MiniWhisper channel; the item is removed again on the way out.
struct KeychainClientTests {
  // MARK: Internal

  /// Unsigned CI cannot access the Data Protection Keychain. Release CI verifies the exported
  /// signature, profile, and access group; this signed app-host test exercises Security.framework.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] == nil))
  func `a secret is stored, read back, replaced, and deleted`() throws {
    let keychain = KeychainStore(service: "com.thurstonsand.MiniWhisperTests.\(UUID())")
    let credential = Credential(.google)
    defer { try? keychain.delete(credential) }

    #expect(try keychain.read(credential) == nil)

    try keychain.store("sk-smoke-first", credential: credential)
    #expect(try keychain.read(credential) == "sk-smoke-first")

    try keychain.store("sk-smoke-second", credential: credential)
    #expect(try keychain.read(credential) == "sk-smoke-second")

    try keychain.delete(credential)
    #expect(try keychain.read(credential) == nil)

    // Deleting what is already gone is the same outcome, so a failed cleanup cannot cascade.
    try keychain.delete(credential)
  }

  /// Legacy per-profile accounts migrate to app-wide service accounts, active profile wins a
  /// conflict, legacy items are removed, and an ElevenLabs key on Most accurate is flagged.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] == nil))
  func `legacy per-profile items migrate to app-wide accounts with active profile winning conflicts`(
  ) throws {
    let service = "com.thurstonsand.MiniWhisperTests.\(UUID())"
    let keychain = KeychainStore(service: service)
    defer {
      for credential in [
        Credential(.google), Credential(.elevenlabs), Credential(.anthropic),
        Credential(service: .host("gateway.internal")),
      ] {
        try? keychain.delete(credential)
      }
      for account in [
        "profile.everyday.google", "profile.accurate.google", "profile.accurate.elevenlabs",
        "profile.custom.endpoint", HaikuRetirement.keyAccount,
      ] {
        SecItemDelete(legacyItem(service: service, account: account))
      }
    }

    // Empty Keychain is a no-op.
    #expect(try keychain.migrateLegacyAccounts(for: .defaults) == .empty)

    addLegacy(service: service, account: "profile.everyday.google", secret: "AIza-everyday")
    addLegacy(service: service, account: "profile.accurate.google", secret: "AIza-accurate")
    addLegacy(service: service, account: "profile.accurate.elevenlabs", secret: "sk_eleven")
    addLegacy(service: service, account: "profile.custom.endpoint", secret: "sk-gw")
    addLegacy(service: service, account: HaikuRetirement.keyAccount, secret: "sk-ant-haiku")

    var profiles = ProfileSettings.defaults
    profiles.active = .accurate
    profiles.custom.endpoint = URL(string: "https://gateway.internal/v1")

    let result = try keychain.migrateLegacyAccounts(for: profiles)

    #expect(result.hadLegacyAccurateScribeKey)
    #expect(
      result.migrated == [
        Credential(.google), Credential(.elevenlabs), Credential(.anthropic),
        Credential(service: .host("gateway.internal")),
      ],
    )
    // Active profile (Most accurate) beat Everyday on Google.
    #expect(try keychain.read(Credential(.google)) == "AIza-accurate")
    #expect(try keychain.read(Credential(.elevenlabs)) == "sk_eleven")
    #expect(try keychain.read(Credential(.anthropic)) == "sk-ant-haiku")
    #expect(try keychain.read(Credential(service: .host("gateway.internal"))) == "sk-gw")

    // Every legacy item is gone; a second run does nothing.
    for account in [
      "profile.everyday.google", "profile.accurate.google", "profile.accurate.elevenlabs",
      "profile.custom.endpoint", HaikuRetirement.keyAccount,
    ] {
      #expect(SecItemCopyMatching(legacyItem(service: service, account: account), nil)
        == errSecItemNotFound)
    }
    #expect(try keychain.migrateLegacyAccounts(for: profiles) == .empty)
  }

  /// When neither conflicting profile is active, lineup order breaks the tie; an already-present
  /// app-wide credential is never overwritten.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] == nil))
  func `lineup order breaks conflicts and existing app-wide keys are preserved`() throws {
    let service = "com.thurstonsand.MiniWhisperTests.\(UUID())"
    let keychain = KeychainStore(service: service)
    defer {
      try? keychain.delete(Credential(.google))
      try? keychain.delete(Credential(.cerebras))
      for account in [
        "profile.everyday.google", "profile.accurate.google", "profile.cerebras.cerebras",
      ] {
        SecItemDelete(legacyItem(service: service, account: account))
      }
    }

    try keychain.store("csk-already-migrated", credential: Credential(.cerebras))
    addLegacy(service: service, account: "profile.everyday.google", secret: "AIza-everyday")
    addLegacy(service: service, account: "profile.accurate.google", secret: "AIza-accurate")
    addLegacy(service: service, account: "profile.cerebras.cerebras", secret: "csk-stale-legacy")

    var profiles = ProfileSettings.defaults
    profiles.active = .cerebras

    let result = try keychain.migrateLegacyAccounts(for: profiles)

    #expect(!result.hadLegacyAccurateScribeKey)
    #expect(result.migrated == [Credential(.google)])
    #expect(try keychain.read(Credential(.google)) == "AIza-everyday")
    #expect(try keychain.read(Credential(.cerebras)) == "csk-already-migrated")
    #expect(SecItemCopyMatching(
      legacyItem(service: service, account: "profile.cerebras.cerebras"), nil,
    ) == errSecItemNotFound)
  }

  @Test func `a keychain failure reports which operation lost`() {
    let error = KeychainError(operation: .store, status: errSecDuplicateItem)

    #expect(error.description.contains("store"))
    #expect(error.description.contains("\(errSecDuplicateItem)"))
  }

  // MARK: Private

  private func addLegacy(service: String, account: String, secret: String) {
    let item: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecUseDataProtectionKeychain as String: true,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecValueData as String: Data(secret.utf8),
    ]
    #expect(SecItemAdd(item as CFDictionary, nil) == errSecSuccess)
  }

  private func legacyItem(service: String, account: String) -> CFDictionary {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecUseDataProtectionKeychain as String: true,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ] as CFDictionary
  }
}
