#if canImport(CAgePTY)
import CAgePTY
#endif
import CryptoKit
import Darwin
import Foundation
import Security

/// Holds a per-session random-salted HMAC-SHA-256 of the passphrase used to unlock a file
/// for RAM editing, without retaining the passphrase itself in memory.
final class EphemeralPassphraseDigest {
    private var salt: Data
    private var digest: Data

    init?(passphrase: String) {
        var saltBytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, saltBytes.count, &saltBytes) == errSecSuccess else {
            return nil
        }
        let saltData = Data(saltBytes)
        saltBytes.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { memset_s(base, raw.count, 0, raw.count) }
        }

        var msg = Data(passphrase.utf8)
        defer {
            msg.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress { memset_s(base, raw.count, 0, raw.count) }
            }
        }
        let key = SymmetricKey(data: saltData)
        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: key)
        self.salt = saltData
        self.digest = Data(mac)
    }

    func matches(_ candidate: String) -> Bool {
        guard !salt.isEmpty, !digest.isEmpty else { return false }
        var msg = Data(candidate.utf8)
        defer {
            msg.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress { memset_s(base, raw.count, 0, raw.count) }
            }
        }
        let key = SymmetricKey(data: salt)
        return HMAC<SHA256>.isValidAuthenticationCode(digest, authenticating: msg, using: key)
    }

    func wipe() {
        salt.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { memset_s(base, raw.count, 0, raw.count) }
        }
        digest.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { memset_s(base, raw.count, 0, raw.count) }
        }
        salt = Data()
        digest = Data()
    }

    deinit {
        wipe()
    }
}

enum AgeError: LocalizedError {
    case binaryNotFound(String)
    case invalidInput(String)
    case outputAlreadyExists(String)
    case executionFailed(String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound(let name):
            return "Could not find '\(name)'. Install age (e.g. `brew install age`) or locate the binary manually."
        case .invalidInput(let message):
            return message
        case .outputAlreadyExists(let path):
            return "Output file already exists: \(path). Choose a different name or confirm overwrite."
        case .executionFailed(let message):
            return message
        }
    }
}

struct BinaryPaths: Sendable {
    var age: String?
    var ageKeygen: String?
    var ageInspect: String?
    var brew: String?

    /// Standard macOS & Homebrew binary directories searched on startup.
    /// Note: `/opt/homebrew/bin` and `/usr/local/bin` are user-writable in standard
    /// Homebrew installations (same-user trust boundary; see SECURITY.md).
    static let searchDirs = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin"
    ]

    static func discover() -> BinaryPaths {
        BinaryPaths(
            age: findExecutable(named: "age"),
            ageKeygen: findExecutable(named: "age-keygen"),
            ageInspect: findExecutable(named: "age-inspect"),
            brew: findExecutable(named: "brew")
        )
    }

    static func findExecutable(named name: String) -> String? {
        for dir in searchDirs {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if isExecutableRegularFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    static func isExecutableRegularFile(atPath path: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
            return false
        }
        return fm.isExecutableFile(atPath: path)
    }
}

enum KeyAlgorithm: Sendable {
    case postQuantumHybrid   // ML-KEM-768 + X25519 (default, age1pq1... / AGE-SECRET-KEY-PQ-1...)
    case classicX25519       // Legacy X25519 (age1... / AGE-SECRET-KEY-1...)
}

struct EncryptionCipherReport: Sendable {
    enum QuantumSafety: Sendable {
        case postQuantum
        case legacyNonPQ
        case unknown
    }

    let badgeTitle: String
    let quantumSafety: QuantumSafety
    let keyWrappingDetail: String
    let payloadCipherDetail: String
    let encodingDetail: String
    let stanzaTypes: [String]
    var isArmored: Bool = false
    var stanzaCount: Int = 1
}

struct HomebrewUpdateStatus: Sendable {
    let isOutdated: Bool
    let installedVersion: String?
    let latestVersion: String?
}

enum AgeRunner {
    static func version(agePath: String) async throws -> String {
        let exec = try requireAbsolutePath(agePath, label: "age binary path")
        let result = try await runProcess(executable: exec, arguments: ["--version"])
        if result.exitCode != 0 {
            throw AgeError.executionFailed(result.stderr.isEmpty ? result.stdout : result.stderr)
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Encryption (Atomic Output Promotion)

    static func encryptWithPassphrase(
        agePath: String,
        inputPath: String,
        outputPath: String,
        passphrase: String,
        armor: Bool = false,
        allowOverwrite: Bool
    ) async throws {
        let exec = try requireAbsolutePath(agePath, label: "age binary path")
        let (resolvedInput, resolvedOutput) = try validateFilePaths(
            inputPath: inputPath,
            outputPath: outputPath,
            allowOverwrite: allowOverwrite
        )
        try validatePassphrase(passphrase)

        try await withAtomicOutputFile(destinationPath: resolvedOutput, ownerOnly: false, allowOverwrite: allowOverwrite) { tempOut in
            var args = ["-e", "-p"]
            if armor { args.append("-a") }
            args.append(contentsOf: ["-o", tempOut, "--", resolvedInput])
            try await runPTYPassphrase(
                executable: exec,
                arguments: args,
                passphrase: passphrase,
                expectsConfirmPrompt: true
            )
        }
    }

    static func encryptWithRecipients(
        agePath: String,
        inputPath: String,
        outputPath: String,
        recipients: [String],
        recipientsFile: String?,
        identityPassphrase: String? = nil,
        armor: Bool = false,
        allowOverwrite: Bool
    ) async throws {
        let exec = try requireAbsolutePath(agePath, label: "age binary path")
        let (resolvedInput, resolvedOutput) = try validateFilePaths(
            inputPath: inputPath,
            outputPath: outputPath,
            allowOverwrite: allowOverwrite
        )
        if let idPass = identityPassphrase {
            try validatePassphrase(idPass)
        }
        let baseArgs = try buildRecipientArgs(recipients: recipients, recipientsFile: recipientsFile, armor: armor)

        try await withAtomicOutputFile(destinationPath: resolvedOutput, ownerOnly: false, allowOverwrite: allowOverwrite) { tempOut in
            var args = baseArgs
            args.append(contentsOf: ["-o", tempOut, "--", resolvedInput])
            if let idPass = identityPassphrase {
                try await runPTYPassphrase(
                    executable: exec,
                    arguments: args,
                    passphrase: idPass,
                    expectsConfirmPrompt: false
                )
            } else {
                let result = try await runProcess(executable: exec, arguments: args)
                if result.exitCode != 0 {
                    throw AgeError.executionFailed(cleanErrorMessage(result.stderr.isEmpty ? result.stdout : result.stderr))
                }
            }
        }
    }

    static func encryptTextWithPassphrase(
        agePath: String,
        plaintext: String,
        outputPath: String,
        passphrase: String,
        armor: Bool = false,
        allowOverwrite: Bool
    ) async throws {
        let exec = try requireAbsolutePath(agePath, label: "age binary path")
        let resolvedOutput = try validateOutputPath(outputPath, allowOverwrite: allowOverwrite)
        guard !plaintext.isEmpty else {
            throw AgeError.invalidInput("Text to encrypt cannot be empty.")
        }
        try validatePassphrase(passphrase)

        try await withAtomicOutputFile(destinationPath: resolvedOutput, ownerOnly: false, allowOverwrite: allowOverwrite) { tempOut in
            var args = ["-e", "-p"]
            if armor { args.append("-a") }
            args.append(contentsOf: ["-o", tempOut])
            let stdinData = Data(plaintext.utf8)
            try await runPTYPassphrase(
                executable: exec,
                arguments: args,
                passphrase: passphrase,
                expectsConfirmPrompt: true,
                stdinData: stdinData
            )
        }
    }

    static func encryptTextWithRecipients(
        agePath: String,
        plaintext: String,
        outputPath: String,
        recipients: [String],
        recipientsFile: String?,
        identityPassphrase: String? = nil,
        armor: Bool = false,
        allowOverwrite: Bool
    ) async throws {
        let exec = try requireAbsolutePath(agePath, label: "age binary path")
        let resolvedOutput = try validateOutputPath(outputPath, allowOverwrite: allowOverwrite)
        guard !plaintext.isEmpty else {
            throw AgeError.invalidInput("Text to encrypt cannot be empty.")
        }
        if let idPass = identityPassphrase {
            try validatePassphrase(idPass)
        }

        let baseArgs = try buildRecipientArgs(recipients: recipients, recipientsFile: recipientsFile, armor: armor)

        try await withAtomicOutputFile(destinationPath: resolvedOutput, ownerOnly: false, allowOverwrite: allowOverwrite) { tempOut in
            var args = baseArgs
            args.append(contentsOf: ["-o", tempOut])
            let stdinData = Data(plaintext.utf8)
            if let idPass = identityPassphrase {
                try await runPTYPassphrase(
                    executable: exec,
                    arguments: args,
                    passphrase: idPass,
                    expectsConfirmPrompt: false,
                    stdinData: stdinData
                )
            } else {
                let result = try await runProcess(executable: exec, arguments: args, stdinData: stdinData)
                if result.exitCode != 0 {
                    throw AgeError.executionFailed(cleanErrorMessage(result.stderr.isEmpty ? result.stdout : result.stderr))
                }
            }
        }
    }

    /// Returns true if `path` appears to be an `.age`-encrypted file (binary or ASCII-armored PEM),
    /// such as a passphrase-encrypted age identity file (`pq-key-encrypted.txt` / `pq-key.txt.age`).
    static func isEncryptedIdentityFile(atPath path: String) -> Bool {
        guard let resolved = standardizeAbsolutePath(path),
              FileManager.default.isReadableFile(atPath: resolved),
              let handle = FileHandle(forReadingAtPath: resolved) else {
            return false
        }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 128), !header.isEmpty,
              let text = String(data: header, encoding: .utf8) else {
            return false
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("age-encryption.org/v1") ||
               trimmed.hasPrefix("-----BEGIN AGE ENCRYPTED FILE-----")
    }

    private enum KeyFileClassification {
        case identityPQ        // AGE-SECRET-KEY-PQ-1...
        case identityClassic   // AGE-SECRET-KEY-1... or SSH private key
        case identityEncrypted // Passphrase-encrypted .age identity file
        case recipientsPQ      // age1pq1...
        case recipientsMixed   // legacy age1... / ssh-...
        case recipientsLarge   // > 1 MB file; cannot classify safely in UI
    }

    private static func classifyKeyOrRecipientsFile(atPath path: String) throws -> KeyFileClassification {
        let resolved = try requireAbsolutePath(path, label: "Key / recipients file path")
        guard FileManager.default.isReadableFile(atPath: resolved) else {
            throw AgeError.invalidInput("Key / recipients file is not readable: \(resolved)")
        }

        if isEncryptedIdentityFile(atPath: resolved) {
            return .identityEncrypted
        }

        // Read the full file up to 1 MB so classic keys past 16 KB are never missed (SALV-007).
        let maxInspectBytes = 1 * 1024 * 1024
        if let attrs = try? FileManager.default.attributesOfItem(atPath: resolved),
           let fileSize = attrs[.size] as? Int,
           fileSize > maxInspectBytes {
            return .recipientsLarge
        }

        guard let handle = FileHandle(forReadingAtPath: resolved) else {
            throw AgeError.invalidInput("Could not open file: \(resolved)")
        }
        defer { try? handle.close() }
        var sample = (try? handle.read(upToCount: maxInspectBytes + 1)) ?? Data()
        defer { zeroData(&sample) }

        if sample.count > maxInspectBytes {
            return .recipientsLarge
        }

        let content = String(data: sample, encoding: .utf8) ?? ""
        let lines = content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        guard !lines.isEmpty else {
            throw AgeError.invalidInput("Selected key / recipients file contains no keys.")
        }

        let hasSecretIdentity = lines.contains {
            $0.hasPrefix("AGE-SECRET-KEY-") || $0.hasPrefix("-----BEGIN")
        }
        if hasSecretIdentity {
            let allPQ = lines.allSatisfy { $0.hasPrefix("AGE-SECRET-KEY-PQ-1") }
            return allPQ ? .identityPQ : .identityClassic
        } else {
            let allPQ = lines.allSatisfy { $0.hasPrefix("age1pq1") }
            return allPQ ? .recipientsPQ : .recipientsMixed
        }
    }

    private static func buildRecipientArgs(
        recipients: [String],
        recipientsFile: String?,
        armor: Bool
    ) throws -> [String] {
        let cleanedRecipients = recipients
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        if cleanedRecipients.isEmpty && (recipientsFile == nil || recipientsFile?.isEmpty == true) {
            throw AgeError.invalidInput("Provide a post-quantum public key (age1pq1…) or select an identity / recipients file.")
        }

        for r in cleanedRecipients {
            guard r.hasPrefix("age1") || r.hasPrefix("ssh-") else {
                throw AgeError.invalidInput("Invalid recipient format: '\(r)'. Expected an 'age1pq1…' or 'age1…' public key.")
            }
        }

        var args = ["-e"]
        if armor { args.append("-a") }

        for r in cleanedRecipients {
            args.append(contentsOf: ["-r", r])
        }
        if let rf = recipientsFile, !rf.isEmpty {
            let resolvedRF = try requireAbsolutePath(rf, label: "Key / recipients file path")
            let kind = try classifyKeyOrRecipientsFile(atPath: resolvedRF)
            switch kind {
            case .identityPQ, .identityClassic, .identityEncrypted:
                // Upstream `age -e -i` encrypts directly to the identity file's public key(s)
                // (and natively prompts in memory if the identity file is itself .age-encrypted).
                args.append(contentsOf: ["-i", resolvedRF])
            case .recipientsPQ, .recipientsMixed, .recipientsLarge:
                args.append(contentsOf: ["-R", resolvedRF])
            }
        }
        return args
    }

    // MARK: - Decryption (Atomic 0600 Temp File & Zero-Disk RAM Stream)

    @discardableResult
    static func decryptWithPassphrase(
        agePath: String,
        inputPath: String,
        outputPath: String,
        passphrase: String,
        allowOverwrite: Bool
    ) async throws -> String {
        let exec = try requireAbsolutePath(agePath, label: "age binary path")
        let (resolvedInput, resolvedOutput) = try validateFilePaths(
            inputPath: inputPath,
            outputPath: outputPath,
            allowOverwrite: allowOverwrite
        )
        try validatePassphrase(passphrase)

        // Pre-creates a 0600 sibling temp file; unlinks on any chunk authentication error or timeout.
        // If the output filename has no extension, infers the file type from magic bytes / UTF-8 before publishing.
        return try await withAtomicOutputFile(
            destinationPath: resolvedOutput,
            ownerOnly: true,
            allowOverwrite: allowOverwrite,
            inferExtensionIfMissing: true
        ) { tempOut in
            let args = ["-d", "-o", tempOut, "--", resolvedInput]
            try await runPTYPassphrase(
                executable: exec,
                arguments: args,
                passphrase: passphrase,
                expectsConfirmPrompt: false
            )
        }
    }

    @discardableResult
    static func decryptWithIdentity(
        agePath: String,
        inputPath: String,
        outputPath: String,
        identityPath: String,
        identityPassphrase: String? = nil,
        allowOverwrite: Bool
    ) async throws -> String {
        let exec = try requireAbsolutePath(agePath, label: "age binary path")
        let (resolvedInput, resolvedOutput) = try validateFilePaths(
            inputPath: inputPath,
            outputPath: outputPath,
            allowOverwrite: allowOverwrite
        )
        let resolvedIdentity = try requireAbsolutePath(identityPath, label: "Identity key file path")
        guard FileManager.default.isReadableFile(atPath: resolvedIdentity) else {
            throw AgeError.invalidInput("Identity (key) file is not readable: \(resolvedIdentity)")
        }
        if let idPass = identityPassphrase {
            try validatePassphrase(idPass)
        }

        // Pre-creates a 0600 sibling temp file; unlinks on any chunk authentication error.
        // If the output filename has no extension, infers the file type from magic bytes / UTF-8 before publishing.
        return try await withAtomicOutputFile(
            destinationPath: resolvedOutput,
            ownerOnly: true,
            allowOverwrite: allowOverwrite,
            inferExtensionIfMissing: true
        ) { tempOut in
            let args = ["-d", "-i", resolvedIdentity, "-o", tempOut, "--", resolvedInput]
            if let idPass = identityPassphrase {
                try await runPTYPassphrase(
                    executable: exec,
                    arguments: args,
                    passphrase: idPass,
                    expectsConfirmPrompt: false
                )
            } else {
                let result = try await runProcess(executable: exec, arguments: args)
                if result.exitCode != 0 {
                    throw AgeError.executionFailed(cleanErrorMessage(result.stderr.isEmpty ? result.stdout : result.stderr))
                }
            }
        }
    }

    static func decryptToMemoryWithPassphrase(
        agePath: String,
        inputPath: String,
        passphrase: String,
        maxBytes: Int = 10 * 1024 * 1024
    ) async throws -> String {
        let exec = try requireAbsolutePath(agePath, label: "age binary path")
        let resolvedInput = try validateReadableInputPath(inputPath)
        try validatePassphrase(passphrase)

        let args = ["-d", "--", resolvedInput]
        var data = try await runPTYPassphrase(
            executable: exec,
            arguments: args,
            passphrase: passphrase,
            expectsConfirmPrompt: false,
            captureStdout: true,
            maxStdoutBytes: maxBytes
        )
        defer { zeroData(&data) }

        guard let text = String(data: data, encoding: .utf8) else {
            throw AgeError.invalidInput("Decrypted content is not valid UTF-8 text. Use 'Save to File' for binary files.")
        }
        return text
    }

    static func decryptToMemoryWithIdentity(
        agePath: String,
        inputPath: String,
        identityPath: String,
        identityPassphrase: String? = nil,
        maxBytes: Int = 10 * 1024 * 1024
    ) async throws -> String {
        let exec = try requireAbsolutePath(agePath, label: "age binary path")
        let resolvedInput = try validateReadableInputPath(inputPath)
        let resolvedIdentity = try requireAbsolutePath(identityPath, label: "Identity key file path")
        guard FileManager.default.isReadableFile(atPath: resolvedIdentity) else {
            throw AgeError.invalidInput("Identity (key) file is not readable: \(resolvedIdentity)")
        }
        if let idPass = identityPassphrase {
            try validatePassphrase(idPass)
        }

        let args = ["-d", "-i", resolvedIdentity, "--", resolvedInput]
        var data: Data
        if let idPass = identityPassphrase {
            data = try await runPTYPassphrase(
                executable: exec,
                arguments: args,
                passphrase: idPass,
                expectsConfirmPrompt: false,
                captureStdout: true,
                maxStdoutBytes: maxBytes
            )
        } else {
            data = try await runProcessRawStdout(executable: exec, arguments: args, maxBytes: maxBytes)
        }
        defer { zeroData(&data) }

        guard let text = String(data: data, encoding: .utf8) else {
            throw AgeError.invalidInput("Decrypted content is not valid UTF-8 text. Use 'Save to File' for binary files.")
        }
        return text
    }

    // MARK: - Keypair Generation (Atomic Replacement Without Pre-Deletion)

    /// Generates a new age keypair to a sibling temporary path with 0600 permissions,
    /// then atomically replaces `outputPath` only after `age-keygen` succeeds (moving any
    /// replaced key file to the Trash when supported).
    static func generateKeypair(
        keygenPath: String,
        outputPath: String,
        algorithm: KeyAlgorithm = .postQuantumHybrid,
        allowOverwrite: Bool
    ) async throws -> String {
        let exec = try requireAbsolutePath(keygenPath, label: "age-keygen binary path")
        let resolvedOutput = try validateOutputPath(outputPath, allowOverwrite: allowOverwrite)
        let fm = FileManager.default

        // Do not pre-create tempPath because `age-keygen -o` refuses existing files.
        let tempPath = makeSiblingTempPath(for: resolvedOutput)
        recordStagedPath(tempPath)
        var promoted = false
        defer {
            if !promoted {
                unlink(tempPath)
            }
            unrecordStagedPath(tempPath)
        }

        let result: ProcessOutput
        switch algorithm {
        case .postQuantumHybrid:
            result = try await runProcess(executable: exec, arguments: ["-pq", "-o", tempPath])
        case .classicX25519:
            let attempt = try await runProcess(executable: exec, arguments: ["-pq=false", "-o", tempPath])
            if attempt.exitCode != 0 && !fm.fileExists(atPath: tempPath) {
                // Fallback for pre-v1.4 binaries where classic X25519 had no -pq flag.
                result = try await runProcess(executable: exec, arguments: ["-o", tempPath])
            } else {
                result = attempt
            }
        }

        if result.exitCode != 0 {
            throw AgeError.executionFailed(cleanErrorMessage(result.stderr.isEmpty ? result.stdout : result.stderr))
        }

        guard chmod(tempPath, S_IRUSR | S_IWUSR) == 0 else {
            let err = String(cString: strerror(errno))
            throw AgeError.executionFailed("Failed to set 0600 permissions on generated key: \(err)")
        }

        // Verify and derive public key from the new key file BEFORE touching any existing key at resolvedOutput.
        let pub = try await publicKey(keygenPath: exec, identityPath: tempPath)

        try publishStagedFile(
            tempPath: tempPath,
            destinationPath: resolvedOutput,
            allowOverwrite: allowOverwrite,
            trashReplacedItem: true
        )
        promoted = true

        return pub
    }

    struct ProtectedKeypairResult {
        let publicKey: String
        let publicKeyPath: String
        let encryptedPrivateKeyPath: String
    }

    /// Generates a new age keypair in an ephemeral 0600 temporary file outside the target folder,
    /// encrypts the private key with `passphrase` into `<dir>/<prefix>-key-encrypted.age`,
    /// writes the clean single-line public key to `<dir>/<prefix>-public.txt`, and immediately
    /// zeroes and unlinks the temporary plaintext key file.
    static func generateProtectedKeypair(
        agePath: String,
        keygenPath: String,
        directoryPath: String,
        passphrase: String,
        algorithm: KeyAlgorithm = .postQuantumHybrid,
        allowOverwrite: Bool
    ) async throws -> ProtectedKeypairResult {
        let ageExec = try requireAbsolutePath(agePath, label: "age binary path")
        let keygenExec = try requireAbsolutePath(keygenPath, label: "age-keygen binary path")
        let resolvedDir = try requireAbsolutePath(directoryPath, label: "Destination folder")
        try validatePassphrase(passphrase)

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedDir, isDirectory: &isDir),
              isDir.boolValue else {
            throw AgeError.invalidInput("Destination is not a valid folder: \(resolvedDir)")
        }

        let prefix = (algorithm == .postQuantumHybrid) ? "pq" : "classic"
        let publicKeyPath = (resolvedDir as NSString).appendingPathComponent("\(prefix)-public.txt")
        let encryptedKeyPath = (resolvedDir as NSString).appendingPathComponent("\(prefix)-key-encrypted.age")

        _ = try validateOutputPath(publicKeyPath, allowOverwrite: allowOverwrite)
        _ = try validateOutputPath(encryptedKeyPath, allowOverwrite: allowOverwrite)

        let tempRawKey = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent(".salvage-rawkey-\(UUID().uuidString).tmp")
        recordStagedPath(tempRawKey)
        defer {
            // Overwrite ephemeral plaintext key file with zeros before unlinking.
            if let handle = FileHandle(forUpdatingAtPath: tempRawKey) {
                if let size = try? handle.seekToEnd(), size > 0 {
                    try? handle.seek(toOffset: 0)
                    let zeros = Data(repeating: 0, count: Int(min(size, 65536)))
                    try? handle.write(contentsOf: zeros)
                    try? handle.synchronize()
                }
                try? handle.close()
            }
            unlink(tempRawKey)
            unrecordStagedPath(tempRawKey)
        }

        let fm = FileManager.default
        let result: ProcessOutput
        switch algorithm {
        case .postQuantumHybrid:
            result = try await runProcess(executable: keygenExec, arguments: ["-pq", "-o", tempRawKey])
        case .classicX25519:
            let attempt = try await runProcess(executable: keygenExec, arguments: ["-pq=false", "-o", tempRawKey])
            if attempt.exitCode != 0 && !fm.fileExists(atPath: tempRawKey) {
                result = try await runProcess(executable: keygenExec, arguments: ["-o", tempRawKey])
            } else {
                result = attempt
            }
        }

        if result.exitCode != 0 {
            throw AgeError.executionFailed(cleanErrorMessage(result.stderr.isEmpty ? result.stdout : result.stderr))
        }

        guard chmod(tempRawKey, S_IRUSR | S_IWUSR) == 0 else {
            let err = String(cString: strerror(errno))
            throw AgeError.executionFailed("Failed to set 0600 permissions on temporary key: \(err)")
        }

        // Derive the exact single-line public key.
        let pub = try await publicKey(keygenPath: keygenExec, identityPath: tempRawKey)

        // Atomically write the passphrase-encrypted private key to the chosen folder.
        try await encryptWithPassphrase(
            agePath: ageExec,
            inputPath: tempRawKey,
            outputPath: encryptedKeyPath,
            passphrase: passphrase,
            armor: false,
            allowOverwrite: allowOverwrite
        )

        // Atomically write the clean single-line public key to the same folder.
        try await withAtomicOutputFile(
            destinationPath: publicKeyPath,
            ownerOnly: false,
            allowOverwrite: allowOverwrite
        ) { tempPub in
            guard let data = (pub + "\n").data(using: .utf8) else {
                throw AgeError.executionFailed("Failed to encode public key as UTF-8.")
            }
            try data.write(to: URL(fileURLWithPath: tempPub), options: [])
        }

        return ProtectedKeypairResult(
            publicKey: pub,
            publicKeyPath: publicKeyPath,
            encryptedPrivateKeyPath: encryptedKeyPath
        )
    }

    static func publicKey(keygenPath: String, identityPath: String) async throws -> String {
        let exec = try requireAbsolutePath(keygenPath, label: "age-keygen binary path")
        let resolvedIdentity = try requireAbsolutePath(identityPath, label: "Key file path")
        guard FileManager.default.isReadableFile(atPath: resolvedIdentity) else {
            throw AgeError.invalidInput("Key file is not readable: \(resolvedIdentity)")
        }
        let result = try await runProcess(executable: exec, arguments: ["-y", "--", resolvedIdentity])
        if result.exitCode != 0 {
            throw AgeError.executionFailed(cleanErrorMessage(result.stderr.isEmpty ? result.stdout : result.stderr))
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Cipher & Stanza Inspection (`age-inspect` + Header Fallback)

    private struct AgeInspectJSON: Decodable {
        let version: String?
        let postquantum: String?
        let armor: Bool?
        let stanza_types: [String]?
    }

    static func describePlannedEncryption(
        isPassphrase: Bool,
        recipients: [String],
        recipientsFile: String?,
        armor: Bool
    ) -> EncryptionCipherReport {
        let encoding = armor ? "ASCII Armor (PEM · -a)" : "Binary (.age v1)"
        let payload = "STREAM · ChaCha20-Poly1305 (64 KiB chunks) + HKDF-SHA-256"

        if isPassphrase {
            return EncryptionCipherReport(
                badgeTitle: "Quantum-Safe Symmetric",
                quantumSafety: .postQuantum,
                keyWrappingDetail: "scrypt Passphrase KDF → ChaCha20-Poly1305 file-key wrap",
                payloadCipherDetail: payload,
                encodingDetail: encoding,
                stanzaTypes: ["scrypt"]
            )
        }

        let cleaned = recipients
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        var hasPQ = cleaned.contains { $0.hasPrefix("age1pq1") }
        var hasLegacy = cleaned.contains { !$0.hasPrefix("age1pq1") }
        var hasUnknownFile = false

        if let rf = recipientsFile, !rf.isEmpty {
            if let kind = try? classifyKeyOrRecipientsFile(atPath: rf) {
                switch kind {
                case .identityPQ, .recipientsPQ:
                    hasPQ = true
                case .identityClassic, .recipientsMixed:
                    hasLegacy = true
                case .recipientsLarge, .identityEncrypted:
                    hasUnknownFile = true
                }
            } else {
                hasUnknownFile = true
            }
        }

        if hasUnknownFile {
            return EncryptionCipherReport(
                badgeTitle: "Unknown (Inspect After Encrypt)",
                quantumSafety: .unknown,
                keyWrappingDetail: "Recipients file could not be fully classified in preview (>1 MB or unreadable)",
                payloadCipherDetail: payload,
                encodingDetail: encoding,
                stanzaTypes: []
            )
        } else if !hasPQ && !hasLegacy {
            return EncryptionCipherReport(
                badgeTitle: "Awaiting Key (PQ Default)",
                quantumSafety: .unknown,
                keyWrappingDetail: "Select a Post-Quantum identity (age1pq1…) or generate one above",
                payloadCipherDetail: payload,
                encodingDetail: encoding,
                stanzaTypes: []
            )
        } else if hasPQ && !hasLegacy {
            return EncryptionCipherReport(
                badgeTitle: "Post-Quantum Hybrid",
                quantumSafety: .postQuantum,
                keyWrappingDetail: "ML-KEM-768 + X25519 Hybrid KEM (mlkem768x25519) + HKDF-SHA-256",
                payloadCipherDetail: payload,
                encodingDetail: encoding,
                stanzaTypes: ["mlkem768x25519"]
            )
        } else if hasPQ && hasLegacy {
            return EncryptionCipherReport(
                badgeTitle: "Mixed (Legacy Key Present)",
                quantumSafety: .legacyNonPQ,
                keyWrappingDetail: "Mixed mlkem768x25519 + Classic X25519 (weakest recipient is non-PQ)",
                payloadCipherDetail: payload,
                encodingDetail: encoding,
                stanzaTypes: ["mlkem768x25519", "X25519"]
            )
        } else {
            return EncryptionCipherReport(
                badgeTitle: "Legacy Classic X25519",
                quantumSafety: .legacyNonPQ,
                keyWrappingDetail: "Classic X25519 ECDH (non-post-quantum) + HKDF-SHA-256",
                payloadCipherDetail: payload,
                encodingDetail: encoding,
                stanzaTypes: ["X25519"]
            )
        }
    }

    static func inspectEncryptedFile(
        atPath path: String,
        inspectBinary: String?
    ) async -> EncryptionCipherReport? {
        guard let resolvedPath = try? requireAbsolutePath(path, label: "Encrypted file path"),
              FileManager.default.isReadableFile(atPath: resolvedPath),
              let inspectBinary,
              BinaryPaths.isExecutableRegularFile(atPath: inspectBinary),
              let out = try? await runProcess(executable: inspectBinary, arguments: ["--json", "--", resolvedPath]),
              out.exitCode == 0,
              let data = out.stdout.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(AgeInspectJSON.self, from: data) else {
            return nil
        }

        return formatInspectionReport(
            stanzas: decoded.stanza_types ?? [],
            pqFlag: decoded.postquantum ?? "unknown",
            armored: decoded.armor ?? false
        )
    }

    private static func formatInspectionReport(
        stanzas: [String],
        pqFlag: String,
        armored: Bool
    ) -> EncryptionCipherReport {
        let uniqueStanzas = Array(NSOrderedSet(array: stanzas)) as? [String] ?? stanzas
        let stanzaDescriptions: [String] = uniqueStanzas.map { s in
            switch s {
            case "mlkem768x25519":
                return "ML-KEM-768 + X25519 Hybrid (mlkem768x25519)"
            case "scrypt":
                return "scrypt Passphrase KDF"
            case "X25519":
                return "Classic X25519 ECDH"
            default:
                return s
            }
        }

        let safety: EncryptionCipherReport.QuantumSafety
        let badge: String
        if pqFlag == "yes" {
            safety = .postQuantum
            badge = uniqueStanzas == ["scrypt"] ? "Quantum-Safe Symmetric" : "Post-Quantum Header"
        } else if pqFlag == "no" {
            safety = .legacyNonPQ
            badge = "Legacy (Non-PQ)"
        } else {
            safety = .unknown
            badge = "Plugin / Custom Stanza"
        }

        return EncryptionCipherReport(
            badgeTitle: badge,
            quantumSafety: safety,
            keyWrappingDetail: stanzaDescriptions.isEmpty ? "Unknown stanza" : stanzaDescriptions.joined(separator: " + "),
            payloadCipherDetail: "STREAM · ChaCha20-Poly1305 + HKDF-SHA-256",
            encodingDetail: armored ? "ASCII Armor (PEM)" : "Binary (.age v1)",
            stanzaTypes: uniqueStanzas,
            isArmored: armored,
            stanzaCount: stanzas.count
        )
    }

    // MARK: - Homebrew Update Check & Upgrade

    private struct BrewOutdatedRoot: Decodable {
        struct Formula: Decodable {
            let name: String
            let installed_versions: [String]
            let current_version: String
        }
        let formulae: [Formula]
    }

    static func checkHomebrewAgeUpdate(
        brewPath: String,
        refreshTapFirst: Bool
    ) async throws -> HomebrewUpdateStatus {
        let exec = try requireAbsolutePath(brewPath, label: "brew binary path")
        let brewEnv = homebrewEnvironment(autoUpdate: false)

        if refreshTapFirst {
            let upd = try await runProcess(
                executable: exec,
                arguments: ["update", "--quiet"],
                environment: brewEnv
            )
            if upd.exitCode != 0 {
                let msg = cleanErrorMessage(upd.stderr.isEmpty ? upd.stdout : upd.stderr)
                throw AgeError.executionFailed(msg.isEmpty ? "brew update failed." : msg)
            }
        }

        let res = try await runProcess(
            executable: exec,
            arguments: ["outdated", "--json=v2", "age"],
            environment: brewEnv
        )
        if res.exitCode != 0 {
            let msg = cleanErrorMessage(res.stderr.isEmpty ? res.stdout : res.stderr)
            throw AgeError.executionFailed(msg.isEmpty ? "brew outdated check failed." : msg)
        }

        if let data = res.stdout.data(using: .utf8),
           let parsed = try? JSONDecoder().decode(BrewOutdatedRoot.self, from: data),
           let formula = parsed.formulae.first(where: { $0.name == "age" || $0.name.hasSuffix("/age") }) {
            return HomebrewUpdateStatus(
                isOutdated: true,
                installedVersion: formula.installed_versions.last,
                latestVersion: formula.current_version
            )
        }

        return HomebrewUpdateStatus(isOutdated: false, installedVersion: nil, latestVersion: nil)
    }

    static func upgradeHomebrewAge(brewPath: String) async throws {
        let exec = try requireAbsolutePath(brewPath, label: "brew binary path")
        let brewEnv = homebrewEnvironment(autoUpdate: false)
        let res = try await runProcess(
            executable: exec,
            arguments: ["upgrade", "age"],
            environment: brewEnv
        )
        if res.exitCode != 0 {
            let msg = cleanErrorMessage(res.stderr.isEmpty ? res.stdout : res.stderr)
            throw AgeError.executionFailed(msg.isEmpty ? "brew upgrade age failed." : msg)
        }
    }

    private static func homebrewEnvironment(autoUpdate: Bool) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["HOMEBREW_NO_ANALYTICS"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["NONINTERACTIVE"] = "1"
        if !autoUpdate {
            env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        }
        return env
    }

    // MARK: - Path Validation, Passphrase Validation & Staged File Tracking

    private static let stagedPathsDefaultsKey = "SalvAge.ActiveStagedPaths"
    private static let stagedPathsLock = NSLock()

    /// Removes any leftover `.*.age-tmp-*` staging files recorded before an unexpected crash or force-quit (SALV-002).
    static func cleanupStaleStagedFiles() {
        stagedPathsLock.lock()
        let recorded = UserDefaults.standard.stringArray(forKey: stagedPathsDefaultsKey) ?? []
        UserDefaults.standard.removeObject(forKey: stagedPathsDefaultsKey)
        stagedPathsLock.unlock()

        for path in recorded {
            let base = (path as NSString).lastPathComponent
            if path.hasPrefix("/") && base.hasPrefix(".") && base.contains(".age-tmp-") {
                unlink(path)
            }
        }
    }

    private static func recordStagedPath(_ path: String) {
        stagedPathsLock.lock()
        defer { stagedPathsLock.unlock() }
        var list = UserDefaults.standard.stringArray(forKey: stagedPathsDefaultsKey) ?? []
        if !list.contains(path) {
            list.append(path)
            UserDefaults.standard.set(list, forKey: stagedPathsDefaultsKey)
        }
    }

    private static func unrecordStagedPath(_ path: String) {
        stagedPathsLock.lock()
        defer { stagedPathsLock.unlock() }
        var list = UserDefaults.standard.stringArray(forKey: stagedPathsDefaultsKey) ?? []
        list.removeAll { $0 == path }
        if list.isEmpty {
            UserDefaults.standard.removeObject(forKey: stagedPathsDefaultsKey)
        } else {
            UserDefaults.standard.set(list, forKey: stagedPathsDefaultsKey)
        }
    }

    /// Rejects empty passphrases and ASCII control characters (< 0x20 or 0x7F) that a canonical PTY
    /// would interpret as editing/control keys such as Ctrl-U, Ctrl-D, or Delete (SALV-001).
    private static func validatePassphrase(_ passphrase: String) throws {
        guard !passphrase.isEmpty else {
            throw AgeError.invalidInput("Passphrase cannot be empty.")
        }
        for byte in passphrase.utf8 {
            if byte < 0x20 || byte == 0x7F {
                throw AgeError.invalidInput("Passphrase cannot contain control characters (ASCII < 0x20 or Delete/0x7F).")
            }
        }
    }

    static func standardizeAbsolutePath(_ rawPath: String) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        return (trimmed as NSString).standardizingPath
    }

    private static func requireAbsolutePath(_ rawPath: String, label: String) throws -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AgeError.invalidInput("\(label) cannot be empty.")
        }
        guard trimmed.hasPrefix("/") else {
            throw AgeError.invalidInput("\(label) must be an absolute path starting with '/'.")
        }
        return (trimmed as NSString).standardizingPath
    }

    private static func validateReadableInputPath(_ inputPath: String) throws -> String {
        let resolvedInput = try requireAbsolutePath(inputPath, label: "Input file path")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedInput, isDirectory: &isDir),
              !isDir.boolValue,
              FileManager.default.isReadableFile(atPath: resolvedInput) else {
            throw AgeError.invalidInput("Input file does not exist or is not a readable regular file.")
        }
        return resolvedInput
    }

    private static func validateFilePaths(
        inputPath: String,
        outputPath: String,
        allowOverwrite: Bool
    ) throws -> (input: String, output: String) {
        let resolvedInput = try validateReadableInputPath(inputPath)
        let resolvedOutput = try validateOutputPath(outputPath, allowOverwrite: allowOverwrite)
        guard resolvedInput != resolvedOutput else {
            throw AgeError.invalidInput("Output path cannot be the same as the input path.")
        }
        return (resolvedInput, resolvedOutput)
    }

    private static func validateOutputPath(_ outputPath: String, allowOverwrite: Bool) throws -> String {
        let resolvedOutput = try requireAbsolutePath(outputPath, label: "Output file path")
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: resolvedOutput, isDirectory: &isDir) {
            if isDir.boolValue {
                throw AgeError.invalidInput("Output path points to a directory, not a file: \(resolvedOutput)")
            }
            if !allowOverwrite {
                throw AgeError.outputAlreadyExists(resolvedOutput)
            }
        }
        return resolvedOutput
    }

    private static func makeSiblingTempPath(for destinationPath: String) -> String {
        let dir = (destinationPath as NSString).deletingLastPathComponent
        let base = (destinationPath as NSString).lastPathComponent
        return (dir as NSString).appendingPathComponent(".\(base).age-tmp-\(UUID().uuidString)")
    }

    /// Atomically publishes a staged sibling file to `destinationPath`.
    /// When `allowOverwrite` is false, enforces no-overwrite atomically at publication time via `RENAME_EXCL`.
    private static func publishStagedFile(
        tempPath: String,
        destinationPath: String,
        allowOverwrite: Bool,
        trashReplacedItem: Bool
    ) throws {
        if !allowOverwrite {
            if renamex_np(tempPath, destinationPath, UInt32(RENAME_EXCL)) != 0 {
                if errno == EEXIST {
                    throw AgeError.outputAlreadyExists(destinationPath)
                }
                let err = String(cString: strerror(errno))
                throw AgeError.executionFailed("Failed to publish output file: \(err)")
            }
            return
        }

        if trashReplacedItem && FileManager.default.fileExists(atPath: destinationPath) {
            try? FileManager.default.trashItem(at: URL(fileURLWithPath: destinationPath), resultingItemURL: nil)
        }

        guard rename(tempPath, destinationPath) == 0 else {
            let err = String(cString: strerror(errno))
            throw AgeError.executionFailed("Failed to publish output file: \(err)")
        }
    }

    /// Pre-creates a sibling temporary file on the destination volume (`0600` when `ownerOnly` is true),
    /// runs `operation(tempPath)`, and atomically promotes it on success—or unlinks it on any failure.
    @discardableResult
    private static func withAtomicOutputFile(
        destinationPath: String,
        ownerOnly: Bool,
        allowOverwrite: Bool,
        inferExtensionIfMissing: Bool = false,
        operation: (String) async throws -> Void
    ) async throws -> String {
        let tempPath = makeSiblingTempPath(for: destinationPath)
        let createMode: mode_t = ownerOnly
            ? (S_IRUSR | S_IWUSR)
            : (S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH)

        let fd = open(tempPath, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, createMode)
        guard fd >= 0 else {
            let err = String(cString: strerror(errno))
            throw AgeError.executionFailed("Could not create temporary output file in destination folder: \(err)")
        }
        close(fd)
        recordStagedPath(tempPath)

        var promoted = false
        defer {
            if !promoted {
                unlink(tempPath)
            }
            unrecordStagedPath(tempPath)
        }

        try await operation(tempPath)

        if ownerOnly {
            guard chmod(tempPath, S_IRUSR | S_IWUSR) == 0 else {
                let err = String(cString: strerror(errno))
                throw AgeError.executionFailed("Failed to enforce 0600 permissions on decrypted file: \(err)")
            }
        }

        var finalDestination = destinationPath
        var finalAllowOverwrite = allowOverwrite
        if inferExtensionIfMissing,
           (destinationPath as NSString).pathExtension.isEmpty,
           let ext = detectFileExtension(atPath: tempPath) {
            finalDestination = destinationPath + "." + ext
            // Since the filename changed, require explicit overwrite approval if the new target exists.
            finalAllowOverwrite = false
        }

        try publishStagedFile(
            tempPath: tempPath,
            destinationPath: finalDestination,
            allowOverwrite: finalAllowOverwrite,
            trashReplacedItem: false
        )
        promoted = true
        return finalDestination
    }

    /// Detects a common file extension from magic bytes (or UTF-8 text content) of a staged decrypted file.
    private static func detectFileExtension(atPath path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var sample = (try? handle.read(upToCount: 4096)) ?? Data()
        defer { zeroData(&sample) }
        guard !sample.isEmpty else { return "txt" }

        let bytes = [UInt8](sample)
        func hasPrefix(_ sig: [UInt8]) -> Bool {
            bytes.count >= sig.count && bytes.prefix(sig.count).elementsEqual(sig)
        }

        if hasPrefix([0x25, 0x50, 0x44, 0x46, 0x2D]) { return "pdf" }                           // %PDF-
        if hasPrefix([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "png" }          // PNG
        if hasPrefix([0xFF, 0xD8, 0xFF]) { return "jpg" }                                         // JPEG
        if hasPrefix([0x47, 0x49, 0x46, 0x38, 0x37, 0x61]) || hasPrefix([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]) {
            return "gif"
        }
        if bytes.count >= 12,
           hasPrefix([0x52, 0x49, 0x46, 0x46]),
           Array(bytes[8..<12]) == [0x57, 0x45, 0x42, 0x50] {
            return "webp"
        }
        if hasPrefix([0x50, 0x4B, 0x03, 0x04]) {                                                  // ZIP / Office OOXML
            if let ascii = String(bytes: bytes, encoding: .isoLatin1) {
                if ascii.contains("word/") { return "docx" }
                if ascii.contains("xl/") { return "xlsx" }
                if ascii.contains("ppt/") { return "pptx" }
            }
            return "zip"
        }
        if hasPrefix([0x1F, 0x8B]) { return "gz" }
        if hasPrefix([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return "7z" }
        if hasPrefix([0x7B, 0x5C, 0x72, 0x74, 0x66]) { return "rtf" }                             // {\rtf
        if hasPrefix([0x53, 0x51, 0x4C, 0x69, 0x74, 0x65, 0x20, 0x66, 0x6F, 0x72, 0x6D, 0x61, 0x74, 0x20, 0x33, 0x00]) {
            return "sqlite"
        }
        if hasPrefix([0x49, 0x44, 0x33]) || hasPrefix([0xFF, 0xFB]) { return "mp3" }
        if bytes.count >= 12, Array(bytes[4..<8]) == [0x66, 0x74, 0x79, 0x70] {                  // ISO BMFF (ftyp)
            let brand = String(bytes: bytes[8..<12], encoding: .ascii) ?? ""
            if brand == "heic" || brand == "heix" || brand == "mif1" { return "heic" }
            if brand == "qt  " { return "mov" }
            return "mp4"
        }

        // Plaintext UTF-8 detection (no NUL bytes)
        if !bytes.contains(0x00), let text = String(data: sample, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("<!DOCTYPE html") || trimmed.hasPrefix("<html") || trimmed.hasPrefix("<HTML") {
                return "html"
            }
            if trimmed.hasPrefix("<?xml") {
                return "xml"
            }
            if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")) {
                // Cap JSON validation at 2 MB to prevent memory exhaustion on large files (SALV-003).
                let maxJSONBytes = 2 * 1024 * 1024
                if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                   let fileSize = attrs[.size] as? Int,
                   fileSize <= maxJSONBytes,
                   var fullData = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                    defer { zeroData(&fullData) }
                    if (try? JSONSerialization.jsonObject(with: fullData)) != nil {
                        return "json"
                    }
                }
            }
            return "txt"
        }

        return nil
    }

    // MARK: - Deadlock-Free & EPIPE-Safe Subprocess Execution

    private struct ProcessOutput: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private final class LockedDataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func append(_ chunk: Data, cap: Int) {
            lock.lock()
            defer { lock.unlock() }
            let remaining = cap - data.count
            if remaining > 0 {
                data.append(chunk.prefix(remaining))
            }
        }

        func takeData() -> Data {
            lock.lock()
            defer { lock.unlock() }
            let out = data
            data = Data()
            return out
        }
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        stdinData: Data? = nil,
        environment: [String: String]? = nil,
        maxCaptureBytes: Int = 4 * 1024 * 1024
    ) async throws -> ProcessOutput {
        try await Task.detached(priority: .userInitiated) {
            try runProcessSync(
                executable: executable,
                arguments: arguments,
                stdinData: stdinData,
                environment: environment,
                maxCaptureBytes: maxCaptureBytes
            )
        }.value
    }

    private static func runProcessSync(
        executable: String,
        arguments: [String],
        stdinData: Data?,
        environment: [String: String]?,
        maxCaptureBytes: Int
    ) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        var inPipe: Pipe?
        if stdinData != nil {
            let pipe = Pipe()
            process.standardInput = pipe
            inPipe = pipe
        } else {
            process.standardInput = FileHandle.nullDevice
        }

        try process.run()

        let group = DispatchGroup()
        let errBox = LockedDataBox()

        if let initialStdin = stdinData, let writeHandle = inPipe?.fileHandleForWriting {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                var localCopy = initialStdin
                defer {
                    try? writeHandle.close()
                    zeroData(&localCopy)
                    group.leave()
                }
                try? writeHandle.write(contentsOf: localCopy)
            }
        }

        let errHandle = errPipe.fileHandleForReading
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            while true {
                let chunk = errHandle.availableData
                if chunk.isEmpty { break }
                errBox.append(chunk, cap: 256 * 1024)
            }
        }

        var outData = Data()
        let outHandle = outPipe.fileHandleForReading
        while true {
            let chunk = outHandle.availableData
            if chunk.isEmpty { break }
            let remaining = maxCaptureBytes - outData.count
            if remaining > 0 {
                outData.append(chunk.prefix(remaining))
            }
        }

        group.wait()
        process.waitUntilExit()

        let errData = errBox.takeData()
        return ProcessOutput(
            exitCode: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }

    private static func runProcessRawStdout(
        executable: String,
        arguments: [String],
        maxBytes: Int
    ) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            try runProcessRawStdoutSync(executable: executable, arguments: arguments, maxBytes: maxBytes)
        }.value
    }

    private static func runProcessRawStdoutSync(
        executable: String,
        arguments: [String],
        maxBytes: Int
    ) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        try process.run()

        let group = DispatchGroup()
        let errBox = LockedDataBox()
        let errHandle = errPipe.fileHandleForReading
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            while true {
                let chunk = errHandle.availableData
                if chunk.isEmpty { break }
                errBox.append(chunk, cap: 256 * 1024)
            }
        }

        var stdoutData = Data()
        let outHandle = outPipe.fileHandleForReading
        while true {
            let chunk = outHandle.availableData
            if chunk.isEmpty { break }
            if stdoutData.count + chunk.count > maxBytes {
                process.terminate()
                group.wait()
                process.waitUntilExit()
                zeroData(&stdoutData)
                throw AgeError.invalidInput("Decrypted content exceeds the \(maxBytes / (1024 * 1024)) MB in-memory limit. Use 'Save to File' instead.")
            }
            stdoutData.append(chunk)
        }

        group.wait()
        process.waitUntilExit()
        let errData = errBox.takeData()

        if process.terminationStatus != 0 {
            zeroData(&stdoutData)
            let errMsg = String(data: errData, encoding: .utf8) ?? ""
            throw AgeError.executionFailed(cleanErrorMessage(errMsg))
        }
        return stdoutData
    }

    // MARK: - PTY Passphrase Runner

    @discardableResult
    private static func runPTYPassphrase(
        executable: String,
        arguments: [String],
        passphrase: String,
        expectsConfirmPrompt: Bool,
        stdinData: Data? = nil,
        captureStdout: Bool = false,
        maxStdoutBytes: Int = 10 * 1024 * 1024
    ) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let fullArgs = [executable] + arguments
            var cStrings: [UnsafeMutablePointer<CChar>?] = fullArgs.map { strdup($0) }
            cStrings.append(nil)
            defer {
                for ptr in cStrings {
                    if let ptr { free(ptr) }
                }
            }

            var masterFD: Int32 = -1
            var stdinFD: Int32 = -1
            var stdoutFD: Int32 = -1
            var pid: pid_t = -1
            let hasStdin = stdinData != nil
            let spawnResult = executable.withCString { execPtr in
                cStrings.withUnsafeMutableBufferPointer { buf in
                    withUnsafeMutablePointer(to: &stdinFD) { stdinPtr in
                        withUnsafeMutablePointer(to: &stdoutFD) { stdoutPtr in
                            age_spawn_pty(
                                execPtr,
                                buf.baseAddress,
                                &masterFD,
                                hasStdin ? stdinPtr : nil,
                                captureStdout ? stdoutPtr : nil,
                                &pid
                            )
                        }
                    }
                }
            }

            guard spawnResult == 0, masterFD >= 0, pid > 0 else {
                let err = String(cString: strerror(errno))
                throw AgeError.executionFailed("Failed to launch age process: \(err)")
            }

            var masterOpen = true
            var stdinOpen = hasStdin && stdinFD >= 0
            var stdoutOpen = captureStdout && stdoutFD >= 0
            var childReaped = false
            var stdinPayload = stdinData ?? Data()
            var stdinOffset = 0

            if stdinOpen {
                let flags = fcntl(stdinFD, F_GETFL, 0)
                if flags >= 0 {
                    _ = fcntl(stdinFD, F_SETFL, flags | O_NONBLOCK)
                }
            }

            defer {
                if masterOpen { close(masterFD) }
                if stdinOpen { close(stdinFD) }
                if stdoutOpen { close(stdoutFD) }
                zeroData(&stdinPayload)
                if !childReaped && pid > 0 {
                    terminateAndReapChild(pid)
                }
            }

            var accumulated = ""
            var stdoutData = Data()
            var sentInitial = false
            var sentConfirm = false
            var buffer = [UInt8](repeating: 0, count: 4096)

            while masterOpen || stdoutOpen || stdinOpen {
                var pfds: [pollfd] = []
                if masterOpen {
                    pfds.append(pollfd(fd: masterFD, events: Int16(POLLIN), revents: 0))
                }
                if stdinOpen {
                    pfds.append(pollfd(fd: stdinFD, events: Int16(POLLOUT), revents: 0))
                }
                if stdoutOpen {
                    pfds.append(pollfd(fd: stdoutFD, events: Int16(POLLIN), revents: 0))
                }

                // Apply the 30s timeout only while waiting on passphrase prompts (or streaming stdin).
                // Once prompts are answered, wait indefinitely (-1) so multi-GB file jobs never time out.
                let promptsAnswered = expectsConfirmPrompt ? (sentInitial && sentConfirm) : sentInitial
                let pollTimeoutMs: Int32 = (promptsAnswered && !stdinOpen) ? -1 : 30_000

                let pollRes = pfds.withUnsafeMutableBufferPointer { buf in
                    poll(buf.baseAddress, nfds_t(buf.count), pollTimeoutMs)
                }

                if pollRes < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if pollRes == 0 {
                    zeroData(&stdoutData)
                    terminateAndReapChild(pid)
                    childReaped = true
                    throw AgeError.executionFailed("Timed out waiting for age passphrase prompt.")
                }

                for pfd in pfds {
                    if pfd.fd == masterFD {
                        if (pfd.revents & Int16(POLLIN)) != 0 {
                            let bytesRead = read(masterFD, &buffer, buffer.count)
                            if bytesRead > 0 {
                                if let chunk = String(bytes: buffer[0..<bytesRead], encoding: .utf8) {
                                    accumulated += chunk

                                    if !sentInitial && accumulated.contains("Enter passphrase") {
                                        try writeSecretLine(passphrase, to: masterFD)
                                        sentInitial = true
                                    } else if sentInitial && !sentConfirm && accumulated.contains("Confirm passphrase") {
                                        try writeSecretLine(passphrase, to: masterFD)
                                        sentConfirm = true
                                    }
                                }
                            } else if bytesRead == 0 || errno == EIO {
                                close(masterFD)
                                masterOpen = false
                            } else if errno != EINTR {
                                close(masterFD)
                                masterOpen = false
                            }
                        } else if (pfd.revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                            close(masterFD)
                            masterOpen = false
                        }
                    } else if pfd.fd == stdinFD {
                        if (pfd.revents & Int16(POLLOUT)) != 0 {
                            if stdinOffset < stdinPayload.count {
                                let written = stdinPayload.withUnsafeBytes { raw -> Int in
                                    guard let base = raw.baseAddress else { return -1 }
                                    return write(stdinFD, base.advanced(by: stdinOffset), stdinPayload.count - stdinOffset)
                                }
                                if written > 0 {
                                    stdinOffset += written
                                } else if written < 0 && errno != EAGAIN && errno != EINTR {
                                    // EPIPE or closed reader: stop writing stdin cleanly and let stderr report why age exited.
                                    close(stdinFD)
                                    stdinOpen = false
                                }
                            }
                            if stdinOffset >= stdinPayload.count {
                                close(stdinFD)
                                stdinOpen = false
                            }
                        } else if (pfd.revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                            close(stdinFD)
                            stdinOpen = false
                        }
                    } else if pfd.fd == stdoutFD {
                        if (pfd.revents & Int16(POLLIN)) != 0 {
                            let bytesRead = read(stdoutFD, &buffer, buffer.count)
                            if bytesRead > 0 {
                                if stdoutData.count + bytesRead > maxStdoutBytes {
                                    zeroData(&stdoutData)
                                    terminateAndReapChild(pid)
                                    childReaped = true
                                    throw AgeError.invalidInput("Decrypted content exceeds the \(maxStdoutBytes / (1024 * 1024)) MB in-memory limit. Use 'Save to File' instead.")
                                }
                                stdoutData.append(buffer, count: bytesRead)
                            } else if bytesRead == 0 {
                                close(stdoutFD)
                                stdoutOpen = false
                            } else if errno != EINTR {
                                close(stdoutFD)
                                stdoutOpen = false
                            }
                        } else if (pfd.revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                            close(stdoutFD)
                            stdoutOpen = false
                        }
                    }
                }
            }

            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
            childReaped = true

            let exitedNormally = (status & 0x7f) == 0
            let exitCode = exitedNormally ? ((status >> 8) & 0xff) : -1

            if !exitedNormally || exitCode != 0 {
                zeroData(&stdoutData)
                let cleaned = cleanPTYOutput(accumulated)
                throw AgeError.executionFailed(cleaned.isEmpty ? "age exited with status \(exitCode)." : cleaned)
            }

            return stdoutData
        }.value
    }

    private static func terminateAndReapChild(_ pid: pid_t) {
        guard pid > 0 else { return }
        _ = kill(pid, SIGTERM)
        var status: Int32 = 0
        for _ in 0..<25 {
            let r = waitpid(pid, &status, WNOHANG)
            if r == pid || (r < 0 && errno == ECHILD) {
                return
            }
            usleep(10_000)
        }
        _ = kill(pid, SIGKILL)
        while waitpid(pid, &status, 0) < 0 {
            if errno != EINTR { break }
        }
    }

    private static func zeroData(_ data: inout Data) {
        guard !data.isEmpty else { return }
        data.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                memset_s(base, raw.count, 0, raw.count)
            }
        }
        data = Data()
    }

    private static func writeSecretLine(_ secret: String, to fd: Int32) throws {
        // Build [UInt8] directly from UTF-8 view without allocating an intermediate `secret + "\n"` String.
        var bytes: [UInt8] = []
        bytes.reserveCapacity(secret.utf8.count + 1)
        bytes.append(contentsOf: secret.utf8)
        bytes.append(0x0A)
        defer {
            bytes.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    memset_s(base, raw.count, 0, raw.count)
                }
            }
        }

        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return write(fd, base.advanced(by: offset), bytes.count - offset)
            }
            if written < 0 {
                if errno == EINTR { continue }
                throw AgeError.executionFailed("Failed to send passphrase to age.")
            }
            offset += written
        }
    }

    private static func cleanPTYOutput(_ raw: String) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                !line.isEmpty
                    && !line.hasPrefix("Enter passphrase")
                    && !line.hasPrefix("Confirm passphrase")
            }
        return cleanErrorMessage(lines.joined(separator: "\n"))
    }

    /// Inspects local network interfaces via POSIX `getifaddrs()` (zero network traffic,
    /// zero extra framework dependencies) and returns active non-loopback interfaces with
    /// an assigned non-link-local IPv4 or IPv6 address (e.g., `["en0"]`).
    static func activeNetworkInterfaces() -> [String] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return []
        }
        defer { freeifaddrs(ifaddrPtr) }

        var active = Set<String>()
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cursor {
            defer { cursor = ptr.pointee.ifa_next }
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = ptr.pointee.ifa_addr else {
                continue
            }

            let family = Int32(addr.pointee.sa_family)
            let name = String(cString: ptr.pointee.ifa_name)
            // Ignore macOS internal peer-to-peer / tunnel interfaces unless they carry a real IP.
            if name.hasPrefix("awdl") || name.hasPrefix("llw") || name.hasPrefix("anpi") || name.hasPrefix("ap") {
                continue
            }

            if family == AF_INET {
                let sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                let ip = UInt32(bigEndian: sin.sin_addr.s_addr)
                // Ignore 169.254.0.0/16 link-local addresses (no active network).
                if (ip & 0xFFFF_0000) != 0xA9FE_0000 && ip != 0 {
                    active.insert(name)
                }
            } else if family == AF_INET6 {
                let sin6 = addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
                let firstByte = sin6.sin6_addr.__u6_addr.__u6_addr8.0
                let secondByte = sin6.sin6_addr.__u6_addr.__u6_addr8.1
                // Ignore fe80::/10 link-local IPv6 addresses.
                let isLinkLocal = (firstByte == 0xFE) && ((secondByte & 0xC0) == 0x80)
                if !isLinkLocal {
                    active.insert(name)
                }
            }
        }
        return active.sorted()
    }

    private static func cleanErrorMessage(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
