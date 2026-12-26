#pragma once

#include <QList>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantMap>

#include <memory>
#include <optional>

#include "age_engine.h"
#include "passphrase_strength.h"

class FilePicker;

class Backend : public QObject {
    Q_OBJECT

    // Engine & navigation
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(bool hasAge READ hasAge NOTIFY binariesChanged)
    Q_PROPERTY(bool hasKeygen READ hasKeygen NOTIFY binariesChanged)
    Q_PROPERTY(QString ageVersion READ ageVersion NOTIFY binariesChanged)
    Q_PROPERTY(QString ageBinaryTooltip READ ageBinaryTooltip NOTIFY binariesChanged)
    Q_PROPERTY(int activePage READ activePage WRITE setActivePage NOTIFY activePageChanged)

    // Status banner
    Q_PROPERTY(QString bannerKind READ bannerKind NOTIFY bannerChanged)
    Q_PROPERTY(QString bannerMessage READ bannerMessage NOTIFY bannerChanged)

    // Encrypt state
    Q_PROPERTY(int encSourceMode READ encSourceMode WRITE setEncSourceMode NOTIFY encryptStateChanged)
    Q_PROPERTY(QString encInputPath READ encInputPath WRITE setEncInputPath NOTIFY encryptStateChanged)
    Q_PROPERTY(QString encPlaintext READ encPlaintext WRITE setEncPlaintext NOTIFY encryptStateChanged)
    Q_PROPERTY(QString encOutputPath READ encOutputPath WRITE setEncOutputPath NOTIFY encryptStateChanged)
    Q_PROPERTY(bool encArmor READ encArmor WRITE setEncArmor NOTIFY encryptStateChanged)
    Q_PROPERTY(int encMethodMode READ encMethodMode WRITE setEncMethodMode NOTIFY encryptStateChanged)
    Q_PROPERTY(QString encRecipientsFile READ encRecipientsFile WRITE setEncRecipientsFile NOTIFY encryptStateChanged)
    Q_PROPERTY(QString encRecipientsText READ encRecipientsText WRITE setEncRecipientsText NOTIFY encryptStateChanged)
    Q_PROPERTY(QString encPassphrase READ encPassphrase WRITE setEncPassphrase NOTIFY encryptPassphraseChanged)
    Q_PROPERTY(QString encConfirmPassphrase READ encConfirmPassphrase WRITE setEncConfirmPassphrase NOTIFY encryptPassphraseChanged)
    Q_PROPERTY(bool encPassphraseMismatch READ encPassphraseMismatch NOTIFY encryptPassphraseChanged)
    Q_PROPERTY(bool encPassphraseReady READ encPassphraseReady NOTIFY encryptPassphraseChanged)

    Q_PROPERTY(bool encStrengthVisible READ encStrengthVisible NOTIFY encryptPassphraseChanged)
    Q_PROPERTY(int encStrengthTier READ encStrengthTier NOTIFY encryptPassphraseChanged)
    Q_PROPERTY(int encStrengthBits READ encStrengthBits NOTIFY encryptPassphraseChanged)
    Q_PROPERTY(QString encStrengthLabel READ encStrengthLabel NOTIFY encryptPassphraseChanged)
    Q_PROPERTY(QString encStrengthDetail READ encStrengthDetail NOTIFY encryptPassphraseChanged)

    Q_PROPERTY(bool encMnemonicVisible READ encMnemonicVisible NOTIFY mnemonicChanged)
    Q_PROPERTY(QString encMnemonicGrid READ encMnemonicGrid NOTIFY mnemonicChanged)
    Q_PROPERTY(QString encMnemonicCountdownText READ encMnemonicCountdownText NOTIFY mnemonicChanged)
    Q_PROPERTY(QString encMnemonicNetworkWarning READ encMnemonicNetworkWarning NOTIFY mnemonicChanged)
    Q_PROPERTY(bool encNoClipboard READ encNoClipboard WRITE setEncNoClipboard NOTIFY mnemonicChanged)

    Q_PROPERTY(bool encCipherInspected READ encCipherInspected NOTIFY encCipherChanged)
    Q_PROPERTY(QString encCipherBadge READ encCipherBadge NOTIFY encCipherChanged)
    Q_PROPERTY(int encCipherSafety READ encCipherSafety NOTIFY encCipherChanged)
    Q_PROPERTY(QString encCipherWrapping READ encCipherWrapping NOTIFY encCipherChanged)
    Q_PROPERTY(QString encCipherPayload READ encCipherPayload NOTIFY encCipherChanged)
    Q_PROPERTY(QString encCipherEncoding READ encCipherEncoding NOTIFY encCipherChanged)

    // Decrypt state
    Q_PROPERTY(int decDestinationMode READ decDestinationMode WRITE setDecDestinationMode NOTIFY decryptStateChanged)
    Q_PROPERTY(QString decInputPath READ decInputPath WRITE setDecInputPath NOTIFY decryptStateChanged)
    Q_PROPERTY(QString decOutputPath READ decOutputPath WRITE setDecOutputPath NOTIFY decryptStateChanged)
    Q_PROPERTY(int decMethodMode READ decMethodMode WRITE setDecMethodMode NOTIFY decryptStateChanged)
    Q_PROPERTY(QString decIdentityPath READ decIdentityPath WRITE setDecIdentityPath NOTIFY decryptStateChanged)
    Q_PROPERTY(QString decPassphrase READ decPassphrase WRITE setDecPassphrase NOTIFY decryptStateChanged)

    Q_PROPERTY(bool decCipherVisible READ decCipherVisible NOTIFY decCipherChanged)
    Q_PROPERTY(QString decCipherBadge READ decCipherBadge NOTIFY decCipherChanged)
    Q_PROPERTY(int decCipherSafety READ decCipherSafety NOTIFY decCipherChanged)
    Q_PROPERTY(QString decCipherWrapping READ decCipherWrapping NOTIFY decCipherChanged)
    Q_PROPERTY(QString decCipherPayload READ decCipherPayload NOTIFY decCipherChanged)
    Q_PROPERTY(QString decCipherEncoding READ decCipherEncoding NOTIFY decCipherChanged)

    Q_PROPERTY(bool decPreviewVisible READ decPreviewVisible NOTIFY previewChanged)
    Q_PROPERTY(QString decPreviewText READ decPreviewText WRITE setDecPreviewText NOTIFY previewChanged)
    Q_PROPERTY(bool decEditingRam READ decEditingRam NOTIFY previewChanged)
    Q_PROPERTY(QString decCountdownText READ decCountdownText NOTIFY previewChanged)

    // Keychain state
    Q_PROPERTY(int keyAlgorithmMode READ keyAlgorithmMode WRITE setKeyAlgorithmMode NOTIFY keychainChanged)
    Q_PROPERTY(QString generatedKeyInfo READ generatedKeyInfo NOTIFY keychainChanged)
    Q_PROPERTY(bool generatedKeyIsPQ READ generatedKeyIsPQ NOTIFY keychainChanged)
    Q_PROPERTY(QString generatedPubKey READ generatedPubKey NOTIFY keychainChanged)
    Q_PROPERTY(bool canUseGeneratedInEncrypt READ canUseGeneratedInEncrypt NOTIFY keychainChanged)
    Q_PROPERTY(QString inspectedKeyInfo READ inspectedKeyInfo NOTIFY keychainChanged)
    Q_PROPERTY(bool inspectedKeyIsPQ READ inspectedKeyIsPQ NOTIFY keychainChanged)
    Q_PROPERTY(QString inspectedPubKey READ inspectedPubKey NOTIFY keychainChanged)

    // Recovery guide
    Q_PROPERTY(QString recoveryGuideText READ recoveryGuideText CONSTANT)

public:
    explicit Backend(FilePicker *picker = nullptr, QObject *parent = nullptr);
    ~Backend() override;

    // Open a file passed on the command line (auto-routes .age/.asc to Decrypt, others to Encrypt).
    void openInitialFile(const QString &path);

    // Getters
    bool busy() const { return m_busy; }
    bool hasAge() const { return !m_binaries.age.isEmpty(); }
    bool hasKeygen() const { return !m_binaries.ageKeygen.isEmpty(); }
    QString ageVersion() const { return m_ageVersion; }
    QString ageBinaryTooltip() const { return m_ageBinaryTooltip; }
    int activePage() const { return m_activePage; }
    void setActivePage(int page);

    QString bannerKind() const { return m_bannerKind; }
    QString bannerMessage() const { return m_bannerMessage; }

    int encSourceMode() const { return m_encSourceMode; }
    void setEncSourceMode(int mode);
    QString encInputPath() const { return m_encInputPath; }
    void setEncInputPath(const QString &path);
    QString encPlaintext() const { return m_encPlaintext; }
    void setEncPlaintext(const QString &text);
    QString encOutputPath() const { return m_encOutputPath; }
    void setEncOutputPath(const QString &path);
    bool encArmor() const { return m_encArmor; }
    void setEncArmor(bool armor);
    int encMethodMode() const { return m_encMethodMode; }
    void setEncMethodMode(int mode);
    QString encRecipientsFile() const { return m_encRecipientsFile; }
    void setEncRecipientsFile(const QString &path);
    QString encRecipientsText() const { return m_encRecipientsText; }
    void setEncRecipientsText(const QString &text);
    QString encPassphrase() const { return m_encPassphrase; }
    void setEncPassphrase(const QString &pass);
    QString encConfirmPassphrase() const { return m_encConfirmPassphrase; }
    void setEncConfirmPassphrase(const QString &confirm);
    bool encPassphraseMismatch() const;
    bool encPassphraseReady() const;

    bool encStrengthVisible() const { return !m_encPassphrase.isEmpty(); }
    int encStrengthTier() const { return static_cast<int>(m_encAssessment.tier); }
    int encStrengthBits() const { return m_encAssessment.estimatedBits; }
    QString encStrengthLabel() const { return m_encAssessment.label; }
    QString encStrengthDetail() const { return m_encAssessment.detail; }

    bool encMnemonicVisible() const { return m_encMnemonicVisible; }
    QString encMnemonicGrid() const { return m_encMnemonicGrid; }
    QString encMnemonicCountdownText() const { return m_encMnemonicCountdownText; }
    QString encMnemonicNetworkWarning() const { return m_encMnemonicNetworkWarning; }
    bool encNoClipboard() const { return m_encNoClipboard; }
    void setEncNoClipboard(bool disabled);

    bool encCipherInspected() const { return m_encCipherInspected; }
    QString encCipherBadge() const { return m_encCipherReport.badgeTitle; }
    int encCipherSafety() const { return static_cast<int>(m_encCipherReport.quantumSafety); }
    QString encCipherWrapping() const { return m_encCipherReport.keyWrappingDetail; }
    QString encCipherPayload() const { return m_encCipherReport.payloadCipherDetail; }
    QString encCipherEncoding() const { return m_encCipherReport.encodingDetail; }

    int decDestinationMode() const { return m_decDestinationMode; }
    void setDecDestinationMode(int mode);
    QString decInputPath() const { return m_decInputPath; }
    void setDecInputPath(const QString &path);
    QString decOutputPath() const { return m_decOutputPath; }
    void setDecOutputPath(const QString &path);
    int decMethodMode() const { return m_decMethodMode; }
    void setDecMethodMode(int mode);
    QString decIdentityPath() const { return m_decIdentityPath; }
    void setDecIdentityPath(const QString &path);
    QString decPassphrase() const { return m_decPassphrase; }
    void setDecPassphrase(const QString &pass);

    bool decCipherVisible() const { return m_decCipherVisible; }
    QString decCipherBadge() const { return m_decCipherReport.badgeTitle; }
    int decCipherSafety() const { return static_cast<int>(m_decCipherReport.quantumSafety); }
    QString decCipherWrapping() const { return m_decCipherReport.keyWrappingDetail; }
    QString decCipherPayload() const { return m_decCipherReport.payloadCipherDetail; }
    QString decCipherEncoding() const { return m_decCipherReport.encodingDetail; }

    bool decPreviewVisible() const { return m_decPreviewVisible; }
    QString decPreviewText() const { return m_decPreviewText; }
    void setDecPreviewText(const QString &text);
    bool decEditingRam() const { return m_decEditingRam; }
    QString decCountdownText() const { return m_decCountdownText; }

    int keyAlgorithmMode() const { return m_keyAlgorithmMode; }
    void setKeyAlgorithmMode(int mode);
    QString generatedKeyInfo() const { return m_generatedKeyInfo; }
    bool generatedKeyIsPQ() const { return m_generatedKeyIsPQ; }
    QString generatedPubKey() const { return m_generatedPubKey; }
    bool canUseGeneratedInEncrypt() const { return m_canUseGeneratedInEncrypt; }
    QString inspectedKeyInfo() const { return m_inspectedKeyInfo; }
    bool inspectedKeyIsPQ() const { return m_inspectedKeyIsPQ; }
    QString inspectedPubKey() const { return m_inspectedPubKey; }

    QString recoveryGuideText() const;

    // Invokable actions for QML
    Q_INVOKABLE void browseEncryptInput();
    Q_INVOKABLE void setEncryptInputFromDrop(const QString &urlOrPath);
    Q_INVOKABLE void browseEncryptOutput();
    Q_INVOKABLE void browseRecipientsFile();
    Q_INVOKABLE void quickCreatePQKey();
    Q_INVOKABLE void pasteIntoEncryptText();
    Q_INVOKABLE void clearEncryptText(bool announce = false);
    Q_INVOKABLE void generateBip39();
    Q_INVOKABLE QVariantMap evaluateDiceRolls(const QString &rolls) const;
    Q_INVOKABLE QStringList activeNetworkInterfaces() const;
    Q_INVOKABLE void generateBip39FromDice(const QString &rolls, bool mixWithOS, bool displayOnly);
    Q_INVOKABLE void copyMnemonic();
    Q_INVOKABLE void hideMnemonic(bool clearFieldsToo = false);
    Q_INVOKABLE void encryptClicked();
    Q_INVOKABLE void confirmEncryptOverwrite();
    Q_INVOKABLE void confirmEncryptWeakPassphrase();
    Q_INVOKABLE void submitEncryptIdentityPassphrase(const QString &passphrase);

    Q_INVOKABLE void browseDecryptInput();
    Q_INVOKABLE void setDecryptInputFromDrop(const QString &urlOrPath);
    Q_INVOKABLE void browseDecryptOutput();
    Q_INVOKABLE void browseIdentityFile();
    Q_INVOKABLE void decryptClicked();
    Q_INVOKABLE void confirmDecryptOverwrite();
    Q_INVOKABLE void submitDecryptIdentityPassphrase(const QString &passphrase);
    Q_INVOKABLE void enterRamEditMode();
    Q_INVOKABLE void discardRamEdits();
    Q_INVOKABLE void saveEditedRamClicked();
    Q_INVOKABLE void confirmMultiRecipientReencrypt();
    Q_INVOKABLE void submitRamEditIdentityPassphrase(const QString &passphrase);
    Q_INVOKABLE void submitRamEditPassphrase(const QString &passphrase);
    Q_INVOKABLE void confirmNewRamEditPassphrase(const QString &confirmPassphrase);
    Q_INVOKABLE void clearDecryptedPreview(bool announce = false);

    Q_INVOKABLE void createProtectedKeypairClicked();
    Q_INVOKABLE void confirmProtectedKeypairOverwrite();
    Q_INVOKABLE void submitProtectedKeypairPassphrase(const QString &passphrase, const QString &confirmPassphrase, bool allowWeak = false);
    Q_INVOKABLE void generateRawKeyClicked();
    Q_INVOKABLE void useGeneratedKeyInEncrypt();
    Q_INVOKABLE void inspectKeyClicked();
    Q_INVOKABLE void copyPublicKey(const QString &pubKey);
    Q_INVOKABLE void savePublicKeyClicked(const QString &pubKey);
    Q_INVOKABLE void locateAge();
    Q_INVOKABLE void locateKeygen();

    Q_INVOKABLE void saveRecoveryGuide();
    Q_INVOKABLE void copyRecoveryGuide();
    Q_INVOKABLE void wipeAllSensitiveData(bool announce = true);
    Q_INVOKABLE void clearStatus();

    void retranslate();

signals:
    void busyChanged();
    void binariesChanged();
    void activePageChanged();
    void bannerChanged();
    void encryptStateChanged();
    void encryptPassphraseChanged();
    void mnemonicChanged();
    void encCipherChanged();
    void decryptStateChanged();
    void decCipherChanged();
    void previewChanged();
    void keychainChanged();

    // Dialog prompts requested by Backend
    void askOverwrite(const QString &context, const QString &path);
    void askWeakPassphrase(const QString &context, const QString &detail);
    void askEncryptedIdentityPassphrase(const QString &context, const QString &filename, const QString &actionLabel);
    void askMultiRecipientWarning(int stanzaCount, const QString &filename);
    void askReenterPassphraseForSave(const QString &filename);
    void askPassphraseMismatchForSave(const QString &filename);
    void askConfirmNewPassphraseForSave(const QString &filename, const QString &warningDetail);
    void askProtectedKeypairOverwrite(const QString &folderName, const QString &pubName, const QString &encKeyName);
    void askProtectedKeypairPassphrase(const QString &encKeyName);

private slots:
    void onFileSelected(const QString &tag, const QString &localPath);
    void onFilePickerFailed(const QString &message);
    void onMnemonicTick();
    void onPreviewTick();
    void onSensitiveClipboardTimeout();

private:
    struct RamPreviewSession {
        QString sourceFilePath;
        bool isArmored = false;
        int stanzaCount = 1;
        bool unlockedWithPassphrase = false;
        QString identityKeyPath;
        bool identityIsEncrypted = false;
        std::shared_ptr<EphemeralPassphraseDigest> passphraseDigest;
    };

    void setBusy(bool busy);
    void showBanner(const QString &kind, const QString &message);
    void refreshBinaryStatus(bool rediscover = true);
    void refreshPlannedEncryptCipher();
    void inspectDecryptInputAsync(const QString &path);
    void applyEncryptInput(const QString &path);
    void applyDecryptInput(const QString &path);
    void presentGeneratedBip39(const QList<int> &indices, bool displayOnly, const QString &sourceLabel);
    void clearClipboardIfUnchanged();
    bool isOverwriteApproved(const QString &outputPath, const QString &confirmedPath) const;

    void runEncrypt(bool allowOverwrite, bool skipWeakWarning, const QString &identityPassphrase);
    void runDecrypt(bool allowOverwrite, const QString &identityPassphrase);
    void showDecryptedPreview(const QString &text, const RamPreviewSession &session);
    void performSaveEditedRam(const RamPreviewSession &session, const QString &updatedText, const QString &passphrase);
    void runQuickPQKeygen(const QString &outputPath);
    void runGenerateRawKey(const QString &outputPath);
    void runProtectedKeypair(const QString &dirPath, const QString &passphrase, bool allowOverwrite);
    void runInspectKey(const QString &identityPath);

    FilePicker *m_picker = nullptr;
    BinaryPaths m_binaries;
    bool m_busy = false;
    QString m_ageVersion;
    QString m_ageBinaryTooltip;
    int m_activePage = 0;

    QString m_bannerKind;
    QString m_bannerMessage;

    // Encrypt state
    int m_encSourceMode = 0;
    QString m_encInputPath;
    QString m_encPlaintext;
    QString m_encOutputPath;
    QString m_encConfirmedOverwritePath;
    bool m_encArmor = false;
    int m_encMethodMode = 0;
    QString m_encRecipientsFile;
    QString m_encRecipientsText;
    QString m_encPassphrase;
    QString m_encConfirmPassphrase;
    bool m_encPassphraseIsGeneratedBip39 = false;
    PassphraseAssessment m_encAssessment;

    bool m_encMnemonicVisible = false;
    QList<int> m_encMnemonicIndices;
    QString m_encMnemonicGrid;
    QString m_encMnemonicSourceLabel;
    QString m_encMnemonicCountdownText;
    QString m_encMnemonicNetworkWarning;
    bool m_encNoClipboard = false;
    int m_encMnemonicRemaining = 0;
    QTimer m_mnemonicTimer;

    QString m_sensitiveClipboardText;
    QTimer m_sensitiveClipboardTimer;

    bool m_encCipherInspected = false;
    EncryptionCipherReport m_encCipherReport;

    // Decrypt state
    int m_decDestinationMode = 0;
    QString m_decInputPath;
    QString m_decOutputPath;
    QString m_decConfirmedOverwritePath;
    int m_decMethodMode = 0;
    QString m_decIdentityPath;
    QString m_decPassphrase;

    quint64 m_decryptInspectEpoch = 0;
    QString m_lastInspectedPath;
    std::optional<EncryptionCipherReport> m_lastInspectedReport;
    bool m_decCipherVisible = false;
    EncryptionCipherReport m_decCipherReport;

    bool m_decPreviewVisible = false;
    QString m_decPreviewText;
    QString m_originalRamPreviewText;
    bool m_decEditingRam = false;
    QString m_decCountdownText;
    int m_decRemainingSeconds = 0;
    quint64 m_decryptPreviewEpoch = 0;
    std::optional<RamPreviewSession> m_ramSession;
    QTimer m_previewTimer;

    // Pending dialog continuation state
    QString m_pendingOverwritePath;
    QString m_pendingRamCandidatePassphrase;
    QString m_pendingProtectedKeyDir;
    bool m_pendingProtectedKeyOverwrite = false;
    QString m_pendingProtectedKeyPassphrase;
    QString m_pendingSavePublicKey;

    // Keychain state
    int m_keyAlgorithmMode = 0;
    QString m_lastGeneratedKeyFilePath;
    QString m_generatedKeyInfo;
    bool m_generatedKeyIsPQ = true;
    QString m_generatedPubKey;
    bool m_canUseGeneratedInEncrypt = false;
    QString m_inspectedKeyInfo;
    bool m_inspectedKeyIsPQ = true;
    QString m_inspectedPubKey;
};
