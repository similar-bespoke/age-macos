#include "bip39.h"
#include "bip39_wordlist.h"

#include <QCryptographicHash>
#include <QHash>

#include <cerrno>
#include <cmath>
#include <cstring>
#include <strings.h>
#include <sys/mman.h>
#include <sys/random.h>

namespace {

// Page-locked raw byte buffer (`mlock`) that prevents Linux from paging raw
// seed entropy to disk swap, and zeroes memory with `explicit_bzero` before
// unlocking and freeing.
class LockedByteBuffer {
public:
    explicit LockedByteBuffer(size_t count) : m_count(count), m_data(new unsigned char[count]()) {
        if (mlock(m_data, m_count) == 0)
            m_locked = true;
    }

    ~LockedByteBuffer() {
        wipe();
        if (m_locked)
            munlock(m_data, m_count);
        delete[] m_data;
    }

    LockedByteBuffer(const LockedByteBuffer &) = delete;
    LockedByteBuffer &operator=(const LockedByteBuffer &) = delete;

    unsigned char *data() { return m_data; }
    const unsigned char *data() const { return m_data; }
    size_t size() const { return m_count; }

    void wipe() {
        if (m_data && m_count > 0)
            explicit_bzero(m_data, m_count);
    }

private:
    size_t m_count = 0;
    unsigned char *m_data = nullptr;
    bool m_locked = false;
};

bool fillOSRandom(unsigned char *buf, size_t len, QString *error) {
    size_t filled = 0;
    while (filled < len) {
        const ssize_t n = getrandom(buf + filled, len - filled, 0);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            *error = QStringLiteral("OS CSPRNG (getrandom) failed: %1").arg(QString::fromLocal8Bit(strerror(errno)));
            return false;
        }
        filled += static_cast<size_t>(n);
    }
    return true;
}

Bip39Result wordIndicesFromLockedEntropy(const LockedByteBuffer &entropy) {
    if (entropy.size() != 32)
        return {false, QStringLiteral("BIP-39 24-word generation requires 32 bytes (256 bits) of entropy."), {}};

    QByteArray digest = QCryptographicHash::hash(
        QByteArrayView(reinterpret_cast<const char *>(entropy.data()), static_cast<qsizetype>(entropy.size())),
        QCryptographicHash::Sha256
    );
    if (digest.isEmpty())
        return {false, QStringLiteral("SHA-256 checksum failed."), {}};

    const unsigned char checksumByte = static_cast<unsigned char>(digest[0]);
    explicit_bzero(digest.data(), static_cast<size_t>(digest.size()));

    // 32 bytes (256 bits) + 1 byte (8-bit checksum) = 33 bytes (264 bits = 24 * 11 bits)
    LockedByteBuffer combined(33);
    std::memcpy(combined.data(), entropy.data(), 32);
    combined.data()[32] = checksumByte;

    QList<int> indices;
    indices.reserve(24);
    for (int wordIndex = 0; wordIndex < 24; ++wordIndex) {
        const int startBit = wordIndex * 11;
        int indexValue = 0;
        for (int bitOffset = 0; bitOffset < 11; ++bitOffset) {
            const int bitPos = startBit + bitOffset;
            const int byteIdx = bitPos / 8;
            const int shift = 7 - (bitPos % 8);
            const int bit = (combined.data()[byteIdx] >> shift) & 1;
            indexValue = (indexValue << 1) | bit;
        }
        indices.append(indexValue);
    }

    combined.wipe();
    return {true, {}, indices};
}

const QHash<QString, int> &wordIndexMap() {
    static const QHash<QString, int> map = []() {
        QHash<QString, int> m;
        m.reserve(static_cast<qsizetype>(kBip39EnglishWordlist.size()));
        for (size_t i = 0; i < kBip39EnglishWordlist.size(); ++i)
            m.insert(QString::fromLatin1(kBip39EnglishWordlist[i]), static_cast<int>(i));
        return m;
    }();
    return map;
}

} // namespace

Bip39Result Bip39Generator::generate24WordIndices() {
    LockedByteBuffer entropy(32);
    QString err;
    if (!fillOSRandom(entropy.data(), entropy.size(), &err))
        return {false, err, {}};
    Bip39Result res = wordIndicesFromLockedEntropy(entropy);
    entropy.wipe();
    return res;
}

Bip39Result Bip39Generator::generate24WordIndicesFromDice(const QString &rawInput, bool mixWithOSRandom) {
    const DiceRollStats stats = diceRollStats(rawInput);
    if (stats.invalidCount > 0)
        return {false, QStringLiteral("Dice rolls may contain only digits 1 through 6 (spaces and line breaks are ignored)."), {}};
    if (stats.validRolls < kMinimumDiceRolls) {
        return {false,
                QStringLiteral("Enter at least %1 six-sided dice rolls for 256-bit entropy (currently %2).")
                    .arg(kMinimumDiceRolls)
                    .arg(stats.validRolls),
                {}};
    }

    QByteArray cleaned;
    cleaned.reserve(stats.validRolls);
    for (const QChar ch : rawInput) {
        if (ch >= QLatin1Char('1') && ch <= QLatin1Char('6'))
            cleaned.append(static_cast<char>(ch.toLatin1()));
    }

    QCryptographicHash hasher(QCryptographicHash::Sha256);
    hasher.addData(cleaned);
    if (!cleaned.isEmpty())
        explicit_bzero(cleaned.data(), static_cast<size_t>(cleaned.size()));

    if (mixWithOSRandom) {
        LockedByteBuffer osEntropy(32);
        QString err;
        if (!fillOSRandom(osEntropy.data(), osEntropy.size(), &err))
            return {false, err, {}};
        hasher.addData(QByteArrayView(reinterpret_cast<const char *>(osEntropy.data()), static_cast<qsizetype>(osEntropy.size())));
        osEntropy.wipe();
    }

    QByteArray digest = hasher.result();
    if (digest.size() != 32)
        return {false, QStringLiteral("SHA-256 entropy derivation failed."), {}};
    LockedByteBuffer lockedEntropy(32);
    for (int i = 0; i < 32; ++i)
        lockedEntropy.data()[i] = static_cast<unsigned char>(digest.at(i));
    if (!digest.isEmpty())
        explicit_bzero(digest.data(), static_cast<size_t>(digest.size()));

    Bip39Result res = wordIndicesFromLockedEntropy(lockedEntropy);
    lockedEntropy.wipe();
    return res;
}

Bip39Result Bip39Generator::encode256BitEntropy(const QByteArray &entropy) {
    if (entropy.size() != 32)
        return {false, QStringLiteral("BIP-39 24-word generation requires 32 bytes (256 bits) of entropy."), {}};
    LockedByteBuffer locked(32);
    std::memcpy(locked.data(), entropy.constData(), 32);
    Bip39Result res = wordIndicesFromLockedEntropy(locked);
    locked.wipe();
    return res;
}

DiceRollStats Bip39Generator::diceRollStats(const QString &rawInput) {
    DiceRollStats stats;
    for (const QChar ch : rawInput) {
        if (ch >= QLatin1Char('1') && ch <= QLatin1Char('6'))
            ++stats.validRolls;
        else if (ch.isSpace())
            continue;
        else
            ++stats.invalidCount;
    }
    stats.estimatedBits = static_cast<double>(stats.validRolls) * std::log2(6.0);
    return stats;
}

QString Bip39Generator::wordAt(int index) {
    if (index < 0 || index >= static_cast<int>(kBip39EnglishWordlist.size()))
        return {};
    return QString::fromLatin1(kBip39EnglishWordlist[static_cast<size_t>(index)]);
}

int Bip39Generator::indexOfWord(const QString &word) {
    return wordIndexMap().value(word, -1);
}

QString Bip39Generator::joinPhrase(const QList<int> &indices) {
    QStringList words;
    words.reserve(indices.size());
    for (int idx : indices)
        words.append(wordAt(idx));
    return words.join(QLatin1Char(' '));
}

QString Bip39Generator::formatWalletGrid(const QList<int> &indices) {
    QStringList words;
    words.reserve(indices.size());
    for (int idx : indices)
        words.append(wordAt(idx));
    return formatWalletGrid(words);
}

QString Bip39Generator::formatWalletGrid(const QStringList &words) {
    QStringList rows;
    const int count = static_cast<int>(words.size());
    const int rowCount = (count + 3) / 4;
    for (int r = 0; r < rowCount; ++r) {
        QStringList cols;
        for (int c = 0; c < 4; ++c) {
            const int idx = r + c * rowCount;
            if (idx < count) {
                QString cell = QStringLiteral("%1. %2")
                                   .arg(idx + 1, 2, 10, QLatin1Char('0'))
                                   .arg(words[idx]);
                if (cell.size() < 15)
                    cell += QString(15 - cell.size(), QLatin1Char(' '));
                cols.append(cell);
            }
        }
        QString row = cols.join(QStringLiteral("  "));
        while (row.endsWith(QLatin1Char(' ')))
            row.chop(1);
        rows.append(row);
    }
    return rows.join(QLatin1Char('\n'));
}
