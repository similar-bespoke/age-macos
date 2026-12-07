#if canImport(CAgePTY)
import CAgePTY
#endif
import Darwin
import Foundation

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

    static let trustedSearchDirs = [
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
        let fm = FileManager.default
        for dir in trustedSearchDirs {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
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
}

struct HomebrewUpdateStatus: Sendable {
    let isOutdated: Bool
    let installedVersion: String?
    let latestVersion: String?
}

enum AgeRunner {
    static func version(agePath: String) async throws -> String {
        let result = try await runProcess(executable: agePath, arguments: ["--version"])
        if result.exitCode != 0 {
            throw AgeError.executionFailed(result.stderr.isEmpty ? result.stdout : result.stderr)
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func encryptWithPassphrase(
        agePath: String,
        inputPath: String,
        outputPath: String,
        passphrase: String,
        armor: Bool = false,
        allowOverwrite: Bool
    ) async throws {
        try validateFilePaths(inputPath: inputPath, outputPath: outputPath, allowOverwrite: allowOverwrite)
        guard !passphrase.isEmpty else {
            throw AgeError.invalidInput("Passphrase cannot be empty.")
        }

        var args = ["-e", "-p"]
        if armor { args.append("-a") }
        args.append(contentsOf: ["-o", outputPath, inputPath])
        try await runPTYPassphrase(executable: agePath, arguments: args, passphrase: passphrase)
    }

    static func encryptWithRecipients(
        agePath: String,
        inputPath: String,
        outputPath: String,
        recipients: [String],
        recipientsFile: String?,
        armor: Bool = false,
        allowOverwrite: Bool
    ) async throws {
        try validateFilePaths(inputPath: inputPath, outputPath: outputPath, allowOverwrite: allowOverwrite)
        var args = try buildRecipientArgs(recipients: recipients, recipientsFile: recipientsFile, armor: armor)
        args.append(contentsOf: ["-o", outputPath, inputPath])

        let result = try await runProcess(executable: agePath, arguments: args)
        if result.exitCode != 0 {
            throw AgeError.executionFailed(cleanErrorMessage(result.stderr.isEmpty ? result.stdout : result.stderr))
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
        try validateOutputPath(outputPath, allowOverwrite: allowOverwrite)
        guard !plaintext.isEmpty else {
            throw AgeError.invalidInput("Text to encrypt cannot be empty.")
        }
        guard !passphrase.isEmpty else {
            throw AgeError.invalidInput("Passphrase cannot be empty.")
        }

        var args = ["-e", "-p"]
        if armor { args.append("-a") }
        args.append(contentsOf: ["-o", outputPath])
        let stdinData = Data(plaintext.utf8)
        try await runPTYPassphrase(
            executable: agePath,
            arguments: args,
            passphrase: passphrase,
            stdinData: stdinData
        )
    }

    static func encryptTextWithRecipients(
        agePath: String,
        plaintext: String,
        outputPath: String,
        recipients: [String],
        recipientsFile: String?,
        armor: Bool = false,
        allowOverwrite: Bool
    ) async throws {
        try validateOutputPath(outputPath, allowOverwrite: allowOverwrite)
        guard !plaintext.isEmpty else {
            throw AgeError.invalidInput("Text to encrypt cannot be empty.")
        }

        var args = try buildRecipientArgs(recipients: recipients, recipientsFile: recipientsFile, armor: armor)
        args.append(contentsOf: ["-o", outputPath])

        let stdinData = Data(plaintext.utf8)
        let result = try await runProcess(executable: agePath, arguments: args, stdinData: stdinData)
        if result.exitCode != 0 {
            throw AgeError.executionFailed(cleanErrorMessage(result.stderr.isEmpty ? result.stdout : result.stderr))
        }
    }

    private enum KeyFileClassification {
        case identityPQ       // AGE-SECRET-KEY-PQ-1...
        case identityClassic  // AGE-SECRET-KEY-1... or SSH private key
        case recipientsPQ     // age1pq1...
        case recipientsMixed  // legacy age1... / ssh-...
    }

    private static func classifyKeyOrRecipientsFile(atPath path: String) throws -> KeyFileClassification {
        guard FileManager.default.isReadableFile(atPath: path) else {
            throw AgeError.invalidInput("Key / recipients file is not readable: \(path)")
        }
        guard let handle = FileHandle(forReadingAtPath: path) else {
            throw AgeError.invalidInput("Could not open file: \(path)")
        }
        defer { try? handle.close() }
        var sample = (try? handle.read(upToCount: 16_384)) ?? Data()
        defer { zeroData(&sample) }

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
            let kind = try classifyKeyOrRecipientsFile(atPath: rf)
            switch kind {
            case .identityPQ, .identityClassic:
                // Upstream `age -e -i` encrypts directly to the identity file's public key(s).
                args.append(contentsOf: ["-i", rf])
            case .recipientsPQ, .recipientsMixed:
                args.append(contentsOf: ["-R", rf])
            }
        }
        return args
    }

    static func decryptWithPassphrase(
        agePath: String,
        inputPath: String,
        outputPath: String,
        passphrase: String,
        allowOverwrite: Bool
    ) async throws {
        try validateFilePaths(inputPath: inputPath, outputPath: outputPath, allowOverwrite: allowOverwrite)
        guard !passphrase.isEmpty else {
            throw AgeError.invalidInput("Passphrase cannot be empty.")
        }

        let args = ["-d", "-o", outputPath, inputPath]
        try await runPTYPassphrase(executable: agePath, arguments: args, passphrase: passphrase)
    }

    static func decryptWithIdentity(
        agePath: String,
        inputPath: String,
        outputPath: String,
        identityPath: String,
        allowOverwrite: Bool
    ) async throws {
        try validateFilePaths(inputPath: inputPath, outputPath: outputPath, allowOverwrite: allowOverwrite)
        guard FileManager.default.isReadableFile(atPath: identityPath) else {
            throw AgeError.invalidInput("Identity (key) file is not readable: \(identityPath)")
        }

        let args = ["-d", "-i", identityPath, "-o", outputPath, inputPath]
        let result = try await runProcess(executable: agePath, arguments: args)
        if result.exitCode != 0 {
            throw AgeError.executionFailed(cleanErrorMessage(result.stderr.isEmpty ? result.stdout : result.stderr))
        }
    }

    static func decryptToMemoryWithPassphrase(
        agePath: String,
        inputPath: String,
        passphrase: String,
        maxBytes: Int = 10 * 1024 * 1024
    ) async throws -> String {
        guard !inputPath.isEmpty, FileManager.default.isReadableFile(atPath: inputPath) else {
            throw AgeError.invalidInput("Input file does not exist or is not readable.")
        }
        guard !passphrase.isEmpty else {
            throw AgeError.invalidInput("Passphrase cannot be empty.")
        }

        let args = ["-d", inputPath]
        var data = try await runPTYPassphrase(
            executable: agePath,
            arguments: args,
            passphrase: passphrase,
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
        maxBytes: Int = 10 * 1024 * 1024
    ) async throws -> String {
        guard !inputPath.isEmpty, FileManager.default.isReadableFile(atPath: inputPath) else {
            throw AgeError.invalidInput("Input file does not exist or is not readable.")
        }
        guard FileManager.default.isReadableFile(atPath: identityPath) else {
            throw AgeError.invalidInput("Identity (key) file is not readable: \(identityPath)")
        }

        let args = ["-d", "-i", identityPath, inputPath]
        var data = try await runProcessRawStdout(executable: agePath, arguments: args, maxBytes: maxBytes)
        defer { zeroData(&data) }

        guard let text = String(data: data, encoding: .utf8) else {
            throw AgeError.invalidInput("Decrypted content is not valid UTF-8 text. Use 'Save to File' for binary files.")
        }
        return text
    }

    /// Generates a new age keypair directly to `outputPath` with 0600 permissions,
    /// defaulting to Post-Quantum Hybrid (`ML-KEM-768 + X25519`, `-pq`).
    static func generateKeypair(
        keygenPath: String,
        outputPath: String,
        algorithm: KeyAlgorithm = .postQuantumHybrid,
        allowOverwrite: Bool
    ) async throws -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: outputPath) {
            if !allowOverwrite {
                throw AgeError.outputAlreadyExists(outputPath)
            }
            try fm.removeItem(atPath: outputPath)
        }

        let result: ProcessOutput
        switch algorithm {
        case .postQuantumHybrid:
            result = try await runProcess(executable: keygenPath, arguments: ["-pq", "-o", outputPath])
        case .classicX25519:
            let attempt = try await runProcess(executable: keygenPath, arguments: ["-pq=false", "-o", outputPath])
            if attempt.exitCode != 0 && !fm.fileExists(atPath: outputPath) {
                // Fallback for pre-v1.4 binaries where classic X25519 had no -pq flag.
                result = try await runProcess(executable: keygenPath, arguments: ["-o", outputPath])
            } else {
                result = attempt
            }
        }

        if result.exitCode != 0 {
            throw AgeError.executionFailed(cleanErrorMessage(result.stderr.isEmpty ? result.stdout : result.stderr))
        }

        // Defense-in-depth: ensure strict owner-only read/write permissions.
        chmod(outputPath, S_IRUSR | S_IWUSR)

        return try await publicKey(keygenPath: keygenPath, identityPath: outputPath)
    }

    static func publicKey(keygenPath: String, identityPath: String) async throws -> String {
        guard FileManager.default.isReadableFile(atPath: identityPath) else {
            throw AgeError.invalidInput("Key file is not readable: \(identityPath)")
        }
        let result = try await runProcess(executable: keygenPath, arguments: ["-y", identityPath])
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

    /// Describes the cryptographic algorithms planned for an upcoming encryption operation.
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

        if let rf = recipientsFile, !rf.isEmpty, let kind = try? classifyKeyOrRecipientsFile(atPath: rf) {
            switch kind {
            case .identityPQ, .recipientsPQ:
                hasPQ = true
            case .identityClassic, .recipientsMixed:
                hasLegacy = true
            }
        }

        if !hasPQ && !hasLegacy {
            // Default empty state before user selects/enters a key: reflect Post-Quantum default.
            return EncryptionCipherReport(
                badgeTitle: "Post-Quantum Default",
                quantumSafety: .postQuantum,
                keyWrappingDetail: "ML-KEM-768 + X25519 Hybrid KEM (mlkem768x25519) + HKDF-SHA-256",
                payloadCipherDetail: payload,
                encodingDetail: encoding,
                stanzaTypes: ["mlkem768x25519"]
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

    /// Inspects an encrypted `.age` file on disk using `age-inspect --json` (or header fallback)
    /// without decrypting it, returning the verified cryptographic algorithms used.
    static func inspectEncryptedFile(
        atPath path: String,
        inspectBinary: String?
    ) async -> EncryptionCipherReport? {
        guard FileManager.default.isReadableFile(atPath: path) else { return nil }

        if let inspectBinary,
           let out = try? await runProcess(executable: inspectBinary, arguments: ["--json", path]),
           out.exitCode == 0,
           let data = out.stdout.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(AgeInspectJSON.self, from: data) {
            return formatInspectionReport(
                stanzas: decoded.stanza_types ?? [],
                pqFlag: decoded.postquantum ?? "unknown",
                armored: decoded.armor ?? false
            )
        }

        return parseAgeHeaderFallback(atPath: path)
    }

    private static func parseAgeHeaderFallback(atPath path: String) -> EncryptionCipherReport? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: 16_384), !prefix.isEmpty else { return nil }

        var armored = false
        var headerText: String?

        if let ascii = String(data: prefix, encoding: .utf8),
           ascii.hasPrefix("-----BEGIN AGE ENCRYPTED FILE-----") {
            armored = true
            let b64Lines = ascii
                .components(separatedBy: .newlines)
                .dropFirst()
                .prefix { !$0.hasPrefix("-----END") }
                .joined()
            if let decoded = Data(base64Encoded: b64Lines, options: .ignoreUnknownCharacters) {
                headerText = String(decoding: decoded.prefix(4096), as: UTF8.self)
            }
        } else {
            headerText = String(decoding: prefix.prefix(4096), as: UTF8.self)
        }

        guard let headerText, headerText.contains("age-encryption.org/v1") else { return nil }

        var stanzas: [String] = []
        for line in headerText.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("---") { break }
            if trimmed.hasPrefix("-> ") {
                let parts = trimmed.components(separatedBy: " ")
                if parts.count >= 2 {
                    stanzas.append(parts[1])
                }
            }
        }

        guard !stanzas.isEmpty else { return nil }
        let allPQ = stanzas.allSatisfy { $0 == "mlkem768x25519" || $0 == "scrypt" }
        let hasKnownNonPQ = stanzas.contains { $0 == "X25519" || $0.hasPrefix("ssh-") }
        let pqFlag = allPQ ? "yes" : (hasKnownNonPQ ? "no" : "unknown")
        return formatInspectionReport(stanzas: stanzas, pqFlag: pqFlag, armored: armored)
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
            badge = uniqueStanzas == ["scrypt"] ? "Quantum-Safe Symmetric" : "Post-Quantum Verified"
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
            stanzaTypes: uniqueStanzas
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
        let brewEnv = homebrewEnvironment(autoUpdate: false)

        if refreshTapFirst {
            let upd = try await runProcess(
                executable: brewPath,
                arguments: ["update", "--quiet"],
                environment: brewEnv
            )
            if upd.exitCode != 0 {
                let msg = cleanErrorMessage(upd.stderr.isEmpty ? upd.stdout : upd.stderr)
                throw AgeError.executionFailed(msg.isEmpty ? "brew update failed." : msg)
            }
        }

        let res = try await runProcess(
            executable: brewPath,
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
        let brewEnv = homebrewEnvironment(autoUpdate: false)
        let res = try await runProcess(
            executable: brewPath,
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

    // MARK: - Private Helpers

    private static func validateFilePaths(
        inputPath: String,
        outputPath: String,
        allowOverwrite: Bool
    ) throws {
        let fm = FileManager.default
        guard !inputPath.isEmpty, fm.isReadableFile(atPath: inputPath) else {
            throw AgeError.invalidInput("Input file does not exist or is not readable.")
        }
        try validateOutputPath(outputPath, allowOverwrite: allowOverwrite)
        let resolvedInput = (inputPath as NSString).standardizingPath
        let resolvedOutput = (outputPath as NSString).standardizingPath
        guard resolvedInput != resolvedOutput else {
            throw AgeError.invalidInput("Output path cannot be the same as the input path.")
        }
    }

    private static func validateOutputPath(_ outputPath: String, allowOverwrite: Bool) throws {
        guard !outputPath.isEmpty else {
            throw AgeError.invalidInput("Output file path cannot be empty.")
        }
        let resolvedOutput = (outputPath as NSString).standardizingPath
        if FileManager.default.fileExists(atPath: resolvedOutput) && !allowOverwrite {
            throw AgeError.outputAlreadyExists(resolvedOutput)
        }
    }

    private struct ProcessOutput: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        stdinData: Data? = nil,
        environment: [String: String]? = nil
    ) async throws -> ProcessOutput {
        try await Task.detached(priority: .userInitiated) {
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

            if var data = stdinData, let writeHandle = inPipe?.fileHandleForWriting {
                writeHandle.write(data)
                try? writeHandle.close()
                zeroData(&data)
            }

            process.waitUntilExit()

            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()

            return ProcessOutput(
                exitCode: process.terminationStatus,
                stdout: String(data: outData, encoding: .utf8) ?? "",
                stderr: String(data: errData, encoding: .utf8) ?? ""
            )
        }.value
    }

    private static func runProcessRawStdout(
        executable: String,
        arguments: [String],
        maxBytes: Int
    ) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            process.standardInput = FileHandle.nullDevice

            try process.run()

            var stdoutData = Data()
            let outHandle = outPipe.fileHandleForReading
            while true {
                let chunk = outHandle.availableData
                if chunk.isEmpty { break }
                if stdoutData.count + chunk.count > maxBytes {
                    process.terminate()
                    zeroData(&stdoutData)
                    throw AgeError.invalidInput("Decrypted content exceeds the \(maxBytes / (1024 * 1024)) MB in-memory limit. Use 'Save to File' instead.")
                }
                stdoutData.append(chunk)
            }

            process.waitUntilExit()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()

            if process.terminationStatus != 0 {
                zeroData(&stdoutData)
                let errMsg = String(data: errData, encoding: .utf8) ?? ""
                throw AgeError.executionFailed(cleanErrorMessage(errMsg))
            }
            return stdoutData
        }.value
    }

    @discardableResult
    private static func runPTYPassphrase(
        executable: String,
        arguments: [String],
        passphrase: String,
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

                let pollRes = pfds.withUnsafeMutableBufferPointer { buf in
                    poll(buf.baseAddress, nfds_t(buf.count), 30_000)
                }

                if pollRes < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if pollRes == 0 {
                    kill(pid, SIGTERM)
                    zeroData(&stdoutData)
                    throw AgeError.executionFailed("Timed out waiting for age.")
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
                                    kill(pid, SIGTERM)
                                    zeroData(&stdoutData)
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
        var bytes = Array((secret + "\n").utf8)
        defer {
            // Zero out the temporary secret buffer before releasing.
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

    private static func cleanErrorMessage(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
