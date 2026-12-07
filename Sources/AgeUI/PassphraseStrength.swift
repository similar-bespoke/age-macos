import Foundation

struct PassphraseAssessment: Sendable {
    enum Tier: Sendable {
        case weak          // < 50 est. bits
        case moderate      // 50..<80 est. bits
        case strong        // 80..<128 est. bits
        case cryptographic // >= 128 est. bits
    }

    let tier: Tier
    let estimatedBits: Int
    let label: String
    let detail: String
}

enum PassphraseStrength {
    private static let bip39Set: Set<String> = Set(BIP39Generator.englishWordlist)

    private static let commonRoots: [String] = [
        "password", "passphrase", "passcode", "qwerty", "letmein", "welcome",
        "admin", "root", "iloveyou", "dragon", "monkey", "football", "baseball",
        "master", "shadow", "sunshine", "princess", "trustno", "secret",
        "salvage", "agevault", "bitcoin", "crypto", "wallet", "default",
        "changeme", "login", "superman", "batman", "starwars", "freedom",
        "whatever", "nothing", "testing", "sample", "correcthorsebatterystaple"
    ]

    private static let keyboardRows: [String] = [
        "1234567890-=",
        "qwertyuiop[]",
        "asdfghjkl;'",
        "zxcvbnm,./",
        "1qaz2wsx3edc4rfv5tgb6yhn7ujm8ik,9ol.0p;/"
    ]

    static func evaluate(_ passphrase: String, isGeneratedBIP39: Bool = false) -> PassphraseAssessment {
        if isGeneratedBIP39 {
            return PassphraseAssessment(
                tier: .cryptographic,
                estimatedBits: 256,
                label: "Cryptographic (256 bits)",
                detail: "24-word BIP-39 phrase (256-bit OS entropy) — exceeds age's 128-bit file key."
            )
        }

        guard !passphrase.isEmpty else {
            return PassphraseAssessment(
                tier: .weak,
                estimatedBits: 0,
                label: "Weak",
                detail: "Enter a passphrase or generate a 24-word BIP-39 recovery phrase."
            )
        }

        // 1. Check multi-word space-separated passphrases (BIP-39 / Diceware style)
        let words = passphrase
            .split(whereSeparator: { $0 == " " })
            .map { String($0) }

        if words.count >= 4 {
            let lowerWords = words.map { $0.lowercased() }
            let joinedNoSpace = lowerWords.joined()
            if joinedNoSpace == "correcthorsebatterystaple" {
                return PassphraseAssessment(
                    tier: .weak,
                    estimatedBits: 12,
                    label: "Weak (~12 est. bits)",
                    detail: "Famous example phrase found in every cracking dictionary — choose random words instead."
                )
            }

            let allBIP39 = lowerWords.allSatisfy { bip39Set.contains($0) }
            let uniqueWords = Set(lowerWords)
            if allBIP39 {
                let sequentialCount = countSequentialBIP39Words(lowerWords)
                let effectiveWords = max(1, uniqueWords.count - sequentialCount)
                let bits = effectiveWords * 11
                var reasons: [String] = []
                if uniqueWords.count < words.count {
                    reasons.append("repeated words detected")
                }
                if sequentialCount > 0 {
                    reasons.append("alphabetical wordlist sequence detected")
                }
                return makeAssessment(
                    bits: bits,
                    customReason: reasons.isEmpty
                        ? "\(words.count) BIP-39 words (~\(bits) est. bits if chosen randomly)."
                        : "BIP-39 words with \(reasons.joined(separator: " and ")) — use Generate 24-Word BIP-39."
                )
            } else {
                // Arbitrary human-chosen multi-word passphrase: conservative ~8 bits per unique word of length >= 3
                let substantialUnique = uniqueWords.filter { $0.count >= 3 }.count
                let bits = substantialUnique * 8
                return makeAssessment(
                    bits: bits,
                    customReason: bits < 50
                        ? "Too few unique words — human-chosen phrases are easier to guess than random words."
                        : nil
                )
            }
        }

        // 2. Single-token / character-based passphrase analysis
        let chars = Array(passphrase)
        let lower = passphrase.lowercased()
        let deLeet = normalizeLeetspeak(lower)

        var warnings: [String] = []
        var penaltyBits: Double = 0

        // Common dictionary root / leaked word match
        for root in commonRoots {
            if lower.contains(root) || deLeet.contains(root) {
                warnings.append("contains a common password pattern")
                // Heavily penalize strings dominated by a common root
                let remaining = max(0, chars.count - root.count)
                penaltyBits += (remaining <= 4) ? 55 : 28
                break
            }
        }

        // Keyboard walks (4+ adjacent keys)
        if containsKeyboardWalk(lower) {
            warnings.append("contains a keyboard sequence")
            penaltyBits += 22
        }

        // Ascending / descending character or digit runs (e.g. 1234, abcd)
        if containsSequentialRun(lower) {
            warnings.append("contains a sequential run (e.g. 1234/abcd)")
            penaltyBits += 18
        }

        // Years / date suffixes (1900-2099)
        if containsYearPattern(lower) {
            warnings.append("contains a year pattern")
            penaltyBits += 10
        }

        // Repeated characters or repeated chunks (e.g. aaaa or abcabc)
        let uniqueCharCount = Set(chars).count
        let repetitionRatio = Double(uniqueCharCount) / Double(max(1, chars.count))
        var effectiveLength = Double(chars.count)
        if hasRepeatedPattern(lower) || repetitionRatio < 0.45 {
            warnings.append("has repeated characters or patterns")
            effectiveLength = min(effectiveLength, Double(uniqueCharCount) * 1.35)
        }

        // Realistic character pool (avoid over-crediting single leading uppercase or trailing digits/symbol)
        let hasLower = chars.contains { $0.isLowercase }
        let upperIndices = chars.indices.filter { chars[$0].isUppercase }
        let digitIndices = chars.indices.filter { chars[$0].isNumber }
        let symbolIndices = chars.indices.filter { !chars[$0].isLetter && !chars[$0].isNumber }

        let onlyTitleCase = (upperIndices.count == 1 && upperIndices.first == 0)
        let onlyTrailingDigits = !digitIndices.isEmpty && digitIndices.allSatisfy { $0 >= chars.count - 4 }
        let onlyTrailingSymbol = (symbolIndices.count == 1 && symbolIndices.first == chars.count - 1)

        var pool = 0.0
        if hasLower { pool += 26 }
        if !upperIndices.isEmpty { pool += onlyTitleCase ? 2 : 26 }
        if !digitIndices.isEmpty { pool += onlyTrailingDigits ? 4 : 10 }
        if !symbolIndices.isEmpty { pool += onlyTrailingSymbol ? 4 : 32 }
        if pool < 2 { pool = 2 }

        let rawBits = effectiveLength * log2(pool)
        // Apply human-predictability discount unless length & diversity look genuinely random
        let looksRandom = (chars.count >= 16 && repetitionRatio >= 0.72 && warnings.isEmpty && !onlyTitleCase && !onlyTrailingDigits)
        let discounted = rawBits * (looksRandom ? 0.92 : 0.75)
        let finalBits = max(0, Int((discounted - penaltyBits).rounded()))

        let customReason: String?
        if !warnings.isEmpty {
            let summary = warnings.prefix(2).joined(separator: "; ")
            customReason = "Significantly weakens encryption (\(summary))."
        } else if chars.count < 12 {
            customReason = "Short passphrase (\(chars.count) chars) — use 16+ random characters or 24 BIP-39 words."
        } else {
            customReason = nil
        }

        return makeAssessment(bits: finalBits, customReason: customReason)
    }

    // MARK: - Helpers

    private static func makeAssessment(bits: Int, customReason: String?) -> PassphraseAssessment {
        let clampedBits = max(0, min(bits, 256))
        if clampedBits < 50 {
            return PassphraseAssessment(
                tier: .weak,
                estimatedBits: clampedBits,
                label: "Weak (~\(clampedBits) est. bits)",
                detail: customReason ?? "Weak passphrase — vulnerable to offline cracking despite scrypt. Use Generate 24-Word BIP-39."
            )
        } else if clampedBits < 80 {
            return PassphraseAssessment(
                tier: .moderate,
                estimatedBits: clampedBits,
                label: "Moderate (~\(clampedBits) est. bits)",
                detail: customReason ?? "Weaker than age's 128-bit file key. Add length or use Generate 24-Word BIP-39 for sensitive archives."
            )
        } else if clampedBits < 128 {
            return PassphraseAssessment(
                tier: .strong,
                estimatedBits: clampedBits,
                label: "Strong (~\(clampedBits) est. bits)",
                detail: customReason ?? "Strong passphrase paired with age's memory-hard scrypt KDF."
            )
        } else {
            return PassphraseAssessment(
                tier: .cryptographic,
                estimatedBits: clampedBits,
                label: "Cryptographic (~\(clampedBits) est. bits)",
                detail: customReason ?? "Matches or exceeds age's 128-bit file key strength."
            )
        }
    }

    private static func normalizeLeetspeak(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "0": out.append("o")
            case "1", "!": out.append("i")
            case "3": out.append("e")
            case "4", "@": out.append("a")
            case "5", "$": out.append("s")
            case "7": out.append("t")
            case "_", "-", ".", " ": continue
            default: out.append(ch)
            }
        }
        return out
    }

    private static func containsKeyboardWalk(_ lower: String) -> Bool {
        guard lower.count >= 4 else { return false }
        let chars = Array(lower)
        for i in 0...(chars.count - 4) {
            let sub = String(chars[i..<(i + 4)])
            let rev = String(sub.reversed())
            for row in keyboardRows {
                if row.contains(sub) || row.contains(rev) {
                    return true
                }
            }
        }
        return false
    }

    private static func containsSequentialRun(_ lower: String) -> Bool {
        let scalars = lower.unicodeScalars.map { Int($0.value) }
        guard scalars.count >= 4 else { return false }
        var asc = 1
        var desc = 1
        for i in 1..<scalars.count {
            let diff = scalars[i] - scalars[i - 1]
            asc = (diff == 1) ? asc + 1 : 1
            desc = (diff == -1) ? desc + 1 : 1
            if asc >= 4 || desc >= 4 { return true }
        }
        return false
    }

    private static func containsYearPattern(_ lower: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: "(19[0-9]{2}|20[0-9]{2})") else { return false }
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        return regex.firstMatch(in: lower, range: range) != nil
    }

    private static func hasRepeatedPattern(_ lower: String) -> Bool {
        guard lower.count >= 6 else { return false }
        let chars = Array(lower)
        // Check 3+ identical consecutive chars
        var run = 1
        for i in 1..<chars.count {
            run = (chars[i] == chars[i - 1]) ? run + 1 : 1
            if run >= 4 { return true }
        }
        // Check exact half-string repeat (e.g. "secretsecret")
        if chars.count % 2 == 0 {
            let half = chars.count / 2
            if chars[0..<half] == chars[half..<chars.count] {
                return true
            }
        }
        return false
    }

    private static func countSequentialBIP39Words(_ words: [String]) -> Int {
        guard words.count >= 2 else { return 0 }
        var indexMap: [String: Int] = [:]
        for (i, w) in BIP39Generator.englishWordlist.enumerated() {
            indexMap[w] = i
        }
        var sequential = 0
        for i in 1..<words.count {
            if let prev = indexMap[words[i - 1]], let cur = indexMap[words[i]], abs(cur - prev) <= 1 {
                sequential += 1
            }
        }
        return sequential
    }
}
