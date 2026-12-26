#include "passphrase_strength.h"
#include "bip39.h"

#include <QCryptographicHash>
#include <QMessageAuthenticationCode>
#include <QRegularExpression>
#include <QSet>
#include <QStringList>

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdlib>
#include <strings.h>
#include <sys/random.h>

namespace {

const QStringList kCommonRoots = {
    QStringLiteral("password"), QStringLiteral("passphrase"), QStringLiteral("passcode"),
    QStringLiteral("qwerty"), QStringLiteral("letmein"), QStringLiteral("welcome"),
    QStringLiteral("admin"), QStringLiteral("root"), QStringLiteral("iloveyou"),
    QStringLiteral("dragon"), QStringLiteral("monkey"), QStringLiteral("football"),
    QStringLiteral("baseball"), QStringLiteral("master"), QStringLiteral("shadow"),
    QStringLiteral("sunshine"), QStringLiteral("princess"), QStringLiteral("trustno"),
    QStringLiteral("secret"), QStringLiteral("salvage"), QStringLiteral("agevault"),
    QStringLiteral("bitcoin"), QStringLiteral("crypto"), QStringLiteral("wallet"),
    QStringLiteral("default"), QStringLiteral("changeme"), QStringLiteral("login"),
    QStringLiteral("superman"), QStringLiteral("batman"), QStringLiteral("starwars"),
    QStringLiteral("freedom"), QStringLiteral("whatever"), QStringLiteral("nothing"),
    QStringLiteral("testing"), QStringLiteral("sample"),
    QStringLiteral("correcthorsebatterystaple")
};

const QStringList kKeyboardRows = {
    QStringLiteral("1234567890-="),
    QStringLiteral("qwertyuiop[]"),
    QStringLiteral("asdfghjkl;'"),
    QStringLiteral("zxcvbnm,./"),
    QStringLiteral("1qaz2wsx3edc4rfv5tgb6yhn7ujm8ik,9ol.0p;/")
};

QString normalizeLeetspeak(const QString &s) {
    QString out;
    out.reserve(s.size());
    for (const QChar ch : s) {
        switch (ch.unicode()) {
        case '0': out.append(QLatin1Char('o')); break;
        case '1':
        case '!': out.append(QLatin1Char('i')); break;
        case '3': out.append(QLatin1Char('e')); break;
        case '4':
        case '@': out.append(QLatin1Char('a')); break;
        case '5':
        case '$': out.append(QLatin1Char('s')); break;
        case '7': out.append(QLatin1Char('t')); break;
        case '_':
        case '-':
        case '.':
        case ' ': break;
        default: out.append(ch); break;
        }
    }
    return out;
}

bool containsKeyboardWalk(const QString &lower) {
    if (lower.size() < 4)
        return false;
    for (qsizetype i = 0; i <= lower.size() - 4; ++i) {
        const QString sub = lower.mid(i, 4);
        QString rev = sub;
        std::reverse(rev.begin(), rev.end());
        for (const QString &row : kKeyboardRows) {
            if (row.contains(sub) || row.contains(rev))
                return true;
        }
    }
    return false;
}

bool containsSequentialRun(const QString &lower) {
    if (lower.size() < 4)
        return false;
    int asc = 1;
    int desc = 1;
    for (qsizetype i = 1; i < lower.size(); ++i) {
        const int diff = static_cast<int>(lower[i].unicode()) - static_cast<int>(lower[i - 1].unicode());
        asc = (diff == 1) ? asc + 1 : 1;
        desc = (diff == -1) ? desc + 1 : 1;
        if (asc >= 4 || desc >= 4)
            return true;
    }
    return false;
}

bool containsYearPattern(const QString &lower) {
    static const QRegularExpression re(QStringLiteral("(19[0-9]{2}|20[0-9]{2})"));
    return re.match(lower).hasMatch();
}

bool hasRepeatedPattern(const QString &lower) {
    if (lower.size() < 6)
        return false;
    int run = 1;
    for (qsizetype i = 1; i < lower.size(); ++i) {
        run = (lower[i] == lower[i - 1]) ? run + 1 : 1;
        if (run >= 4)
            return true;
    }
    if (lower.size() % 2 == 0) {
        const qsizetype half = lower.size() / 2;
        if (lower.left(half) == lower.mid(half))
            return true;
    }
    return false;
}

int countSequentialBip39Words(const QStringList &words) {
    if (words.size() < 2)
        return 0;
    int sequential = 0;
    for (qsizetype i = 1; i < words.size(); ++i) {
        const int prev = Bip39Generator::indexOfWord(words[i - 1]);
        const int cur = Bip39Generator::indexOfWord(words[i]);
        if (prev >= 0 && cur >= 0 && std::abs(cur - prev) <= 1)
            ++sequential;
    }
    return sequential;
}

PassphraseAssessment makeAssessment(int bits, const QString &customReason) {
    const int clamped = std::clamp(bits, 0, 256);
    if (clamped < 50) {
        return {
            PassphraseAssessment::Tier::Weak,
            clamped,
            QStringLiteral("Weak (~%1 est. bits)").arg(clamped),
            customReason.isEmpty()
                ? QStringLiteral("Weak passphrase — vulnerable to offline cracking despite scrypt. Use Generate 24-Word BIP-39.")
                : customReason
        };
    }
    if (clamped < 80) {
        return {
            PassphraseAssessment::Tier::Moderate,
            clamped,
            QStringLiteral("Moderate (~%1 est. bits)").arg(clamped),
            customReason.isEmpty()
                ? QStringLiteral("Weaker than age's 128-bit file key. Add length or use Generate 24-Word BIP-39 for sensitive archives.")
                : customReason
        };
    }
    if (clamped < 128) {
        return {
            PassphraseAssessment::Tier::Strong,
            clamped,
            QStringLiteral("Strong (~%1 est. bits)").arg(clamped),
            customReason.isEmpty()
                ? QStringLiteral("Strong passphrase paired with age's memory-hard scrypt KDF.")
                : customReason
        };
    }
    return {
        PassphraseAssessment::Tier::Cryptographic,
        clamped,
        QStringLiteral("Cryptographic (~%1 est. bits)").arg(clamped),
        customReason.isEmpty()
            ? QStringLiteral("Matches or exceeds age's 128-bit file key strength.")
            : customReason
    };
}

} // namespace

PassphraseAssessment PassphraseStrength::evaluate(const QString &passphrase, bool isGeneratedBIP39) {
    if (isGeneratedBIP39) {
        return {
            PassphraseAssessment::Tier::Cryptographic,
            256,
            QStringLiteral("Cryptographic (256 bits)"),
            QStringLiteral("24-word BIP-39 phrase (256-bit OS entropy) — exceeds age's 128-bit file key.")
        };
    }

    if (passphrase.isEmpty()) {
        return {
            PassphraseAssessment::Tier::Weak,
            0,
            QStringLiteral("Weak"),
            QStringLiteral("Enter a passphrase or generate a 24-word BIP-39 recovery phrase.")
        };
    }

    // 1. Multi-word space-separated passphrases (BIP-39 / Diceware style)
    const QStringList words = passphrase.split(QLatin1Char(' '), Qt::SkipEmptyParts);
    if (words.size() >= 4) {
        QStringList lowerWords;
        lowerWords.reserve(words.size());
        for (const QString &w : words)
            lowerWords.append(w.toLower());

        if (lowerWords.join(QString()) == QStringLiteral("correcthorsebatterystaple")) {
            return {
                PassphraseAssessment::Tier::Weak,
                12,
                QStringLiteral("Weak (~12 est. bits)"),
                QStringLiteral("Famous example phrase found in every cracking dictionary — choose random words instead.")
            };
        }

        bool allBip39 = true;
        QSet<QString> uniqueWords;
        for (const QString &w : lowerWords) {
            uniqueWords.insert(w);
            if (Bip39Generator::indexOfWord(w) < 0)
                allBip39 = false;
        }

        if (allBip39) {
            const int sequentialCount = countSequentialBip39Words(lowerWords);
            const int effectiveWords = std::max(1, static_cast<int>(uniqueWords.size()) - sequentialCount);
            const int bits = effectiveWords * 11;
            QStringList reasons;
            if (uniqueWords.size() < words.size())
                reasons.append(QStringLiteral("repeated words detected"));
            if (sequentialCount > 0)
                reasons.append(QStringLiteral("alphabetical wordlist sequence detected"));
            const QString reason = reasons.isEmpty()
                                       ? QStringLiteral("%1 BIP-39 words (~%2 est. bits if chosen randomly).").arg(words.size()).arg(bits)
                                       : QStringLiteral("BIP-39 words with %1 — use Generate 24-Word BIP-39.").arg(reasons.join(QStringLiteral(" and ")));
            return makeAssessment(bits, reason);
        }

        int substantialUnique = 0;
        for (const QString &w : uniqueWords) {
            if (w.size() >= 3)
                ++substantialUnique;
        }
        const int bits = substantialUnique * 8;
        return makeAssessment(
            bits,
            bits < 50 ? QStringLiteral("Too few unique words — human-chosen phrases are easier to guess than random words.") : QString()
        );
    }

    // 2. Single-token / character-based passphrase analysis
    const QString lower = passphrase.toLower();
    const QString deLeet = normalizeLeetspeak(lower);
    const int len = static_cast<int>(passphrase.size());

    QStringList warnings;
    double penaltyBits = 0.0;

    for (const QString &root : kCommonRoots) {
        if (lower.contains(root) || deLeet.contains(root)) {
            warnings.append(QStringLiteral("contains a common password pattern"));
            const int remaining = std::max(0, len - static_cast<int>(root.size()));
            penaltyBits += (remaining <= 4) ? 55.0 : 28.0;
            break;
        }
    }

    if (containsKeyboardWalk(lower)) {
        warnings.append(QStringLiteral("contains a keyboard sequence"));
        penaltyBits += 22.0;
    }
    if (containsSequentialRun(lower)) {
        warnings.append(QStringLiteral("contains a sequential run (e.g. 1234/abcd)"));
        penaltyBits += 18.0;
    }
    if (containsYearPattern(lower)) {
        warnings.append(QStringLiteral("contains a year pattern"));
        penaltyBits += 10.0;
    }

    QSet<QChar> uniqueChars;
    for (const QChar ch : passphrase)
        uniqueChars.insert(ch);
    const int uniqueCount = static_cast<int>(uniqueChars.size());
    const double repetitionRatio = static_cast<double>(uniqueCount) / static_cast<double>(std::max(1, len));
    double effectiveLength = static_cast<double>(len);
    if (hasRepeatedPattern(lower) || repetitionRatio < 0.45) {
        warnings.append(QStringLiteral("has repeated characters or patterns"));
        effectiveLength = std::min(effectiveLength, static_cast<double>(uniqueCount) * 1.35);
    }

    bool hasLower = false;
    QList<int> upperIndices;
    QList<int> digitIndices;
    QList<int> symbolIndices;
    for (int i = 0; i < len; ++i) {
        const QChar ch = passphrase[i];
        if (ch.isLower()) hasLower = true;
        else if (ch.isUpper()) upperIndices.append(i);
        else if (ch.isDigit()) digitIndices.append(i);
        else symbolIndices.append(i);
    }

    const bool onlyTitleCase = (upperIndices.size() == 1 && upperIndices.first() == 0);
    bool onlyTrailingDigits = !digitIndices.isEmpty();
    for (int idx : digitIndices) {
        if (idx < len - 4) {
            onlyTrailingDigits = false;
            break;
        }
    }
    const bool onlyTrailingSymbol = (symbolIndices.size() == 1 && symbolIndices.first() == len - 1);

    double pool = 0.0;
    if (hasLower) pool += 26.0;
    if (!upperIndices.isEmpty()) pool += onlyTitleCase ? 2.0 : 26.0;
    if (!digitIndices.isEmpty()) pool += onlyTrailingDigits ? 4.0 : 10.0;
    if (!symbolIndices.isEmpty()) pool += onlyTrailingSymbol ? 4.0 : 32.0;
    if (pool < 2.0) pool = 2.0;

    const double rawBits = effectiveLength * std::log2(pool);
    const bool looksRandom = (len >= 16 && repetitionRatio >= 0.72 && warnings.isEmpty() && !onlyTitleCase && !onlyTrailingDigits);
    const double discounted = rawBits * (looksRandom ? 0.92 : 0.75);
    const int finalBits = std::max(0, static_cast<int>(std::lround(discounted - penaltyBits)));

    QString customReason;
    if (!warnings.isEmpty()) {
        customReason = QStringLiteral("Significantly weakens encryption (%1).").arg(warnings.mid(0, 2).join(QStringLiteral("; ")));
    } else if (len < 12) {
        customReason = QStringLiteral("Short passphrase (%1 chars) — use 16+ random characters or 24 BIP-39 words.").arg(len);
    }

    return makeAssessment(finalBits, customReason);
}

// MARK: - EphemeralPassphraseDigest

EphemeralPassphraseDigest::~EphemeralPassphraseDigest() {
    wipe();
}

bool EphemeralPassphraseDigest::init(const QString &passphrase) {
    wipe();

    QByteArray salt(32, Qt::Uninitialized);
    size_t filled = 0;
    while (filled < 32) {
        const ssize_t n = getrandom(salt.data() + filled, 32 - filled, 0);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            explicit_bzero(salt.data(), static_cast<size_t>(salt.size()));
            return false;
        }
        filled += static_cast<size_t>(n);
    }

    QByteArray msg = passphrase.toUtf8();
    QByteArray mac = QMessageAuthenticationCode::hash(msg, salt, QCryptographicHash::Sha256);
    if (!msg.isEmpty())
        explicit_bzero(msg.data(), static_cast<size_t>(msg.size()));

    m_salt = std::move(salt);
    m_digest = std::move(mac);
    return true;
}

bool EphemeralPassphraseDigest::matches(const QString &candidate) const {
    if (m_salt.isEmpty() || m_digest.isEmpty())
        return false;

    QByteArray msg = candidate.toUtf8();
    QByteArray candidateMac = QMessageAuthenticationCode::hash(msg, m_salt, QCryptographicHash::Sha256);
    if (!msg.isEmpty())
        explicit_bzero(msg.data(), static_cast<size_t>(msg.size()));

    bool equal = (candidateMac.size() == m_digest.size());
    unsigned char diff = 0;
    if (equal) {
        for (qsizetype i = 0; i < m_digest.size(); ++i)
            diff |= static_cast<unsigned char>(candidateMac[i] ^ m_digest[i]);
        equal = (diff == 0);
    }

    if (!candidateMac.isEmpty())
        explicit_bzero(candidateMac.data(), static_cast<size_t>(candidateMac.size()));
    return equal;
}

void EphemeralPassphraseDigest::wipe() {
    if (!m_salt.isEmpty()) {
        explicit_bzero(m_salt.data(), static_cast<size_t>(m_salt.size()));
        m_salt.clear();
    }
    if (!m_digest.isEmpty()) {
        explicit_bzero(m_digest.data(), static_cast<size_t>(m_digest.size()));
        m_digest.clear();
    }
}
