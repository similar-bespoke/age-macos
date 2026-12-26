#pragma once

#include <QByteArray>
#include <QString>

struct PassphraseAssessment {
    enum class Tier {
        Weak,          // < 50 est. bits
        Moderate,      // 50..<80 est. bits
        Strong,        // 80..<128 est. bits
        Cryptographic  // >= 128 est. bits
    };

    Tier tier = Tier::Weak;
    int estimatedBits = 0;
    QString label;
    QString detail;
};

class PassphraseStrength {
public:
    static PassphraseAssessment evaluate(const QString &passphrase, bool isGeneratedBIP39 = false);
};

// Holds a per-session random-salted HMAC-SHA-256 of the passphrase used to
// unlock a file for RAM editing, without retaining the passphrase itself in
// memory.
class EphemeralPassphraseDigest {
public:
    EphemeralPassphraseDigest() = default;
    ~EphemeralPassphraseDigest();

    EphemeralPassphraseDigest(const EphemeralPassphraseDigest &) = delete;
    EphemeralPassphraseDigest &operator=(const EphemeralPassphraseDigest &) = delete;

    bool init(const QString &passphrase);
    bool matches(const QString &candidate) const;
    bool isValid() const { return !m_salt.isEmpty() && !m_digest.isEmpty(); }
    void wipe();

private:
    QByteArray m_salt;
    QByteArray m_digest;
};
