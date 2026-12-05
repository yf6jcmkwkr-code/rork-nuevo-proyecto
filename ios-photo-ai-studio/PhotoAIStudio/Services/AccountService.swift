import Foundation
import CommonCrypto
import Observation

nonisolated struct StoredCredential: Codable, Sendable {
    let userID: UUID
    let email: String
    let salt: Data
    let hash: Data
    let iterations: UInt32
    let createdAt: Date
}

nonisolated struct Session: Codable, Sendable, Equatable {
    let userID: UUID
    let email: String
}

enum AccountError: LocalizedError {
    case invalidEmail, weakPassword, alreadyExists, wrongCredentials, keychain

    var errorDescription: String? {
        switch self {
        case .invalidEmail: "Introduce un correo electrónico válido."
        case .weakPassword: "La contraseña debe tener al menos 8 caracteres."
        case .alreadyExists: "Ya existe una cuenta con este correo en este iPhone."
        case .wrongCredentials: "Correo o contraseña incorrectos."
        case .keychain: "No se pudo guardar la credencial en el llavero del iPhone."
        }
    }
}

/// Local account manager: passwords are never stored, only a PBKDF2-SHA256 hash with salt, kept in the Keychain.
@Observable
final class AccountService {
    private static let credentialService = "studio.photoai.credentials"
    private static let sessionService = "studio.photoai.session"
    private static let sessionAccount = "current"

    private(set) var session: Session?

    init() {
        if let data = Keychain.get(service: Self.sessionService, account: Self.sessionAccount),
           let saved = try? JSONDecoder().decode(Session.self, from: data) {
            session = saved
        }
    }

    func register(email rawEmail: String, password: String) throws {
        let email = normalize(rawEmail)
        guard isValid(email) else { throw AccountError.invalidEmail }
        guard password.count >= 8 else { throw AccountError.weakPassword }
        guard Keychain.get(service: Self.credentialService, account: email) == nil else { throw AccountError.alreadyExists }

        let salt = Self.randomSalt()
        let iterations: UInt32 = 210_000
        let hash = Self.derive(password: password, salt: salt, iterations: iterations)
        let credential = StoredCredential(userID: UUID(), email: email, salt: salt, hash: hash, iterations: iterations, createdAt: .now)
        guard let data = try? JSONEncoder().encode(credential),
              Keychain.set(data, service: Self.credentialService, account: email) else { throw AccountError.keychain }
        try startSession(Session(userID: credential.userID, email: email))
    }

    func signIn(email rawEmail: String, password: String) throws {
        let email = normalize(rawEmail)
        guard let data = Keychain.get(service: Self.credentialService, account: email),
              let credential = try? JSONDecoder().decode(StoredCredential.self, from: data) else {
            throw AccountError.wrongCredentials
        }
        let hash = Self.derive(password: password, salt: credential.salt, iterations: credential.iterations)
        guard Self.constantTimeEqual(hash, credential.hash) else { throw AccountError.wrongCredentials }
        try startSession(Session(userID: credential.userID, email: email))
    }

    func signOut() {
        Keychain.delete(service: Self.sessionService, account: Self.sessionAccount)
        session = nil
    }

    /// Removes the credential and every file of this account from the device.
    func deleteAccount() {
        guard let session else { return }
        Keychain.delete(service: Self.credentialService, account: session.email)
        UserStorage(userID: session.userID).deleteEverything()
        UserDefaults.standard.removeObject(forKey: PrivacySettings.key(for: session.userID))
        signOut()
    }

    private func startSession(_ newSession: Session) throws {
        guard let data = try? JSONEncoder().encode(newSession),
              Keychain.set(data, service: Self.sessionService, account: Self.sessionAccount) else { throw AccountError.keychain }
        session = newSession
    }

    private func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func isValid(_ email: String) -> Bool {
        let parts = email.split(separator: "@")
        return parts.count == 2 && parts[1].contains(".") && !parts[0].isEmpty && email.count >= 6
    }

    private static func randomSalt() -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes)
    }

    private static func derive(password: String, salt: Data, iterations: UInt32) -> Data {
        var derived = [UInt8](repeating: 0, count: 32)
        let passwordData = Array(password.utf8)
        salt.withUnsafeBytes { saltBuffer in
            let saltPtr = saltBuffer.bindMemory(to: UInt8.self).baseAddress
            passwordData.withUnsafeBufferPointer { pwBuffer in
                pwBuffer.baseAddress?.withMemoryRebound(to: Int8.self, capacity: passwordData.count) { pwPtr in
                    _ = CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2), pwPtr, passwordData.count,
                        saltPtr, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations,
                        &derived, derived.count
                    )
                }
            }
        }
        return Data(derived)
    }

    private static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }
}

/// Per-account privacy choices. External processing is off until the user turns it on.
struct PrivacySettings: Codable {
    var allowExternalProcessing = false
    var allowPaidProviders = false

    static func key(for userID: UUID) -> String { "privacy.\(userID.uuidString)" }

    static func load(for userID: UUID) -> PrivacySettings {
        guard let data = UserDefaults.standard.data(forKey: key(for: userID)),
              let value = try? JSONDecoder().decode(PrivacySettings.self, from: data) else { return PrivacySettings() }
        return value
    }

    func save(for userID: UUID) {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key(for: userID))
        }
    }
}
