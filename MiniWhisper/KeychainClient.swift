import AppSettings
import ComposableArchitecture
import Foundation
import Security

// MARK: - LegacyKeychainMigrationResult

struct LegacyKeychainMigrationResult: Equatable {
  static let empty = Self(migrated: [], hadLegacyAccurateScribeKey: false)

  let migrated: Set<Credential>
  let hadLegacyAccurateScribeKey: Bool
}

// MARK: - KeychainClient

/// The app's only non-JSON persistence: generic-password items in the Data Protection Keychain,
/// one per service credential. The service is the running channel, so the three channels can never
/// read each other's credentials any more than they can share a TCC grant. Existence is answered
/// by reading rather than by a marker in settings, so the file and the keychain cannot disagree
/// about whether a key is there.
@DependencyClient struct KeychainClient {
  var store: @Sendable (String, Credential) throws -> Void
  var read: @Sendable (Credential) throws -> String?
  var delete: @Sendable (Credential) throws -> Void
  var migrateLegacyAccounts: @Sendable (ProfileSettings) throws -> LegacyKeychainMigrationResult = {
    _ in .empty
  }
}

// MARK: DependencyKey

extension KeychainClient: DependencyKey {
  static let liveValue: Self = {
    let keychain = KeychainStore(service: Channel.bundleIdentifier)
    return Self(
      store: { secret, credential in try keychain.store(secret, credential: credential) },
      read: { credential in try keychain.read(credential) },
      delete: { credential in try keychain.delete(credential) },
      migrateLegacyAccounts: { profiles in try keychain.migrateLegacyAccounts(for: profiles) },
    )
  }()

  /// An empty Keychain, as a fresh one is. Writes stay unimplemented: a test that stores a key
  /// has to say so.
  static let testValue: Self = {
    var keychain = Self()
    keychain.read = { _ in nil }
    keychain.migrateLegacyAccounts = { _ in .empty }
    return keychain
  }()
}

extension DependencyValues {
  var keychain: KeychainClient {
    get { self[KeychainClient.self] }
    set { self[KeychainClient.self] = newValue }
  }
}

// MARK: - KeychainError

struct KeychainError: Error, Equatable {
  enum Operation: String {
    case store
    case read
    case delete
  }

  let operation: Operation
  let status: OSStatus
}

// MARK: CustomStringConvertible

extension KeychainError: CustomStringConvertible {
  var description: String {
    let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
    return "Keychain \(operation.rawValue) failed: \(message) (\(status))"
  }
}

// MARK: - KeychainStore

struct KeychainStore {
  // MARK: Lifecycle

  init(service: String) {
    self.service = service
  }

  // MARK: Internal

  static let legacyAccurateScribeAccount = "profile.accurate.elevenlabs"

  /// An update-then-add rather than delete-then-add, so a failed write leaves the previous key
  /// intact instead of leaving the user with no key at all.
  func store(_ secret: String, credential: Credential) throws {
    let secretData = Data(secret.utf8)
    let updates = [kSecValueData as String: secretData] as CFDictionary
    let updated = SecItemUpdate(query(for: credential) as CFDictionary, updates)
    switch updated {
    case errSecSuccess:
      return
    case errSecItemNotFound:
      var item = query(for: credential)
      item[kSecValueData as String] = secretData
      item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
      let added = SecItemAdd(item as CFDictionary, nil)
      if added == errSecDuplicateItem {
        let retried = SecItemUpdate(query(for: credential) as CFDictionary, updates)
        guard retried == errSecSuccess else {
          throw KeychainError(operation: .store, status: retried)
        }
        return
      }
      guard added == errSecSuccess else {
        throw KeychainError(operation: .store, status: added)
      }
    default:
      throw KeychainError(operation: .store, status: updated)
    }
  }

  func read(_ credential: Credential) throws -> String? {
    try read(account: credential.account)
  }

  func delete(_ credential: Credential) throws {
    try delete(account: credential.account)
  }

  /// Copies per-profile `profile.<id>.<provider>` items into app-wide `credential.<service>`
  /// accounts (active profile wins conflicts, then lineup order) and deletes the legacy items.
  func migrateLegacyAccounts(for profiles: ProfileSettings) throws
    -> LegacyKeychainMigrationResult
  {
    let legacyAccounts = try Set(listAccounts().filter { $0.hasPrefix("profile.") })
    guard !legacyAccounts.isEmpty else {
      return .empty
    }

    var migrated: Set<Credential> = []
    var hadLegacyAccurateScribeKey = false

    for (legacyAccount, destination) in legacyMigrationPlan(for: profiles)
      where legacyAccounts.contains(legacyAccount)
    {
      let secret = try read(account: legacyAccount)
      if legacyAccount == Self.legacyAccurateScribeAccount, secret != nil {
        hadLegacyAccurateScribeKey = true
      }
      if let secret, let destination, try read(destination) == nil {
        try store(secret, credential: destination)
        migrated.insert(destination)
      }
      try delete(account: legacyAccount)
    }

    return LegacyKeychainMigrationResult(
      migrated: migrated, hadLegacyAccurateScribeKey: hadLegacyAccurateScribeKey,
    )
  }

  // MARK: Private

  private let service: String

  private func legacyMigrationPlan(for profiles: ProfileSettings) -> [(String, Credential?)] {
    let orderedProfiles = [profiles.active] + ProfileID.allCases.filter { $0 != profiles.active }
    var entries: [(String, Credential?)] = []
    for id in orderedProfiles {
      switch id {
      case .everyday:
        entries.append((
          "profile.everyday.google",
          profiles.profile(.everyday).endpointLeg?.credential,
        ))
      case .accurate:
        let scribeOverride = profiles.legacyScribeOverride ?? profiles.scribeRetirement?.speech
          ?? profiles.custom.speech
        let scribeDestination = scribeOverride?.endpoint.map(Credential.init(endpoint:))
          ?? Credential(.elevenlabs)
        entries.append((Self.legacyAccurateScribeAccount, scribeDestination))
        entries.append((
          "profile.accurate.google",
          profiles.profile(.accurate).endpointLeg?.credential,
        ))
      case .cerebras:
        entries.append((
          "profile.cerebras.cerebras",
          profiles.profile(.cerebras).endpointLeg?.credential,
        ))
      case .custom:
        entries.append((
          "profile.custom.endpoint",
          profiles.custom.endpoint.map(Credential.init(endpoint:)),
        ))
      case .offline:
        break
      }
    }
    let haikuDestination = profiles.haikuRetirement.map { Credential(endpoint: $0.endpoint) }
      ?? Credential(.anthropic)
    entries.append((HaikuRetirement.keyAccount, haikuDestination))
    return entries
  }

  private func listAccounts() throws -> [String] {
    let item: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecUseDataProtectionKeychain as String: true,
      kSecAttrService as String: service,
      kSecMatchLimit as String: kSecMatchLimitAll,
      kSecReturnAttributes as String: true,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(item as CFDictionary, &result)
    switch status {
    case errSecSuccess:
      guard let rows = result as? [[String: Any]] else {
        throw KeychainError(operation: .read, status: errSecDecode)
      }
      return rows.compactMap { $0[kSecAttrAccount as String] as? String }
    case errSecItemNotFound:
      return []
    default:
      throw KeychainError(operation: .read, status: status)
    }
  }

  private func read(account: String) throws -> String? {
    var item = query(account: account)
    item[kSecReturnData as String] = true
    item[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(item as CFDictionary, &result)
    switch status {
    case errSecSuccess:
      guard let data = result as? Data, let secret = String(data: data, encoding: .utf8) else {
        throw KeychainError(operation: .read, status: errSecDecode)
      }
      return secret
    case errSecItemNotFound:
      return nil
    default:
      throw KeychainError(operation: .read, status: status)
    }
  }

  private func delete(account: String) throws {
    let status = SecItemDelete(query(account: account) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw KeychainError(operation: .delete, status: status)
    }
  }

  private func query(for credential: Credential) -> [String: Any] {
    query(account: credential.account)
  }

  private func query(account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecUseDataProtectionKeychain as String: true,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }
}
