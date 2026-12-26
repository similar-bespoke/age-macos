#pragma once

#include <QByteArray>
#include <QString>
#include <QStringList>

#include <optional>

struct BinaryPaths {
    QString age;
    QString ageKeygen;
    QString ageInspect;

    static BinaryPaths discover();
    static QString findExecutable(const QString &name);
    static bool isExecutableRegularFile(const QString &path);
};

enum class KeyAlgorithm {
    PostQuantumHybrid, // ML-KEM-768 + X25519 (default: age1pq1... / AGE-SECRET-KEY-PQ-1...)
    ClassicX25519      // Legacy X25519 (age1... / AGE-SECRET-KEY-1...)
};

enum class QuantumSafety {
    PostQuantum,
    LegacyNonPQ,
    Unknown
};

struct EncryptionCipherReport {
    QString badgeTitle;
    QuantumSafety quantumSafety = QuantumSafety::Unknown;
    QString keyWrappingDetail;
    QString payloadCipherDetail;
    QString encodingDetail;
    QStringList stanzaTypes;
    bool isArmored = false;
    int stanzaCount = 1;
};

struct ProtectedKeypairResult {
    QString publicKey;
    QString publicKeyPath;
    QString encryptedPrivateKeyPath;
};

struct AgeResult {
    bool ok = false;
    bool outputAlreadyExists = false;
    QString existingOutputPath;
    QString errorMessage;
    QString value; // Optional string payload (version, finalPath, plaintext, publicKey)
};

struct ProtectedKeypairOpResult {
    bool ok = false;
    QString errorMessage;
    ProtectedKeypairResult result;
};

class AgeEngine {
public:
    static AgeResult version(const QString &agePath);

    static AgeResult encryptWithPassphrase(
        const QString &agePath,
        const QString &inputPath,
        const QString &outputPath,
        const QString &passphrase,
        bool armor,
        bool allowOverwrite
    );

    static AgeResult encryptWithRecipients(
        const QString &agePath,
        const QString &inputPath,
        const QString &outputPath,
        const QStringList &recipients,
        const QString &recipientsFile,
        const QString &identityPassphrase,
        bool armor,
        bool allowOverwrite
    );

    static AgeResult encryptTextWithPassphrase(
        const QString &agePath,
        const QString &plaintext,
        const QString &outputPath,
        const QString &passphrase,
        bool armor,
        bool allowOverwrite
    );

    static AgeResult encryptTextWithRecipients(
        const QString &agePath,
        const QString &plaintext,
        const QString &outputPath,
        const QStringList &recipients,
        const QString &recipientsFile,
        const QString &identityPassphrase,
        bool armor,
        bool allowOverwrite
    );

    static AgeResult decryptWithPassphrase(
        const QString &agePath,
        const QString &inputPath,
        const QString &outputPath,
        const QString &passphrase,
        bool allowOverwrite
    );

    static AgeResult decryptWithIdentity(
        const QString &agePath,
        const QString &inputPath,
        const QString &outputPath,
        const QString &identityPath,
        const QString &identityPassphrase,
        bool allowOverwrite
    );

    static AgeResult decryptToMemoryWithPassphrase(
        const QString &agePath,
        const QString &inputPath,
        const QString &passphrase,
        qsizetype maxBytes = 10 * 1024 * 1024
    );

    static AgeResult decryptToMemoryWithIdentity(
        const QString &agePath,
        const QString &inputPath,
        const QString &identityPath,
        const QString &identityPassphrase,
        qsizetype maxBytes = 10 * 1024 * 1024
    );

    static AgeResult generateKeypair(
        const QString &keygenPath,
        const QString &outputPath,
        KeyAlgorithm algorithm,
        bool allowOverwrite
    );

    static ProtectedKeypairOpResult generateProtectedKeypair(
        const QString &agePath,
        const QString &keygenPath,
        const QString &directoryPath,
        const QString &passphrase,
        KeyAlgorithm algorithm,
        bool allowOverwrite
    );

    static AgeResult publicKey(const QString &keygenPath, const QString &identityPath);

    static bool isEncryptedIdentityFile(const QString &path);

    static EncryptionCipherReport describePlannedEncryption(
        bool isPassphrase,
        const QStringList &recipients,
        const QString &recipientsFile,
        bool armor
    );

    static std::optional<EncryptionCipherReport> inspectEncryptedFile(
        const QString &path,
        const QString &inspectBinary
    );

    static QString standardizeAbsolutePath(const QString &rawPath);
    static void cleanupStaleStagedFiles();
    static QStringList activeNetworkInterfaces();
    static void zeroBytes(QByteArray &data);
};
