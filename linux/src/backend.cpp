#include "backend.h"
#include "bip39.h"
#include "portalfilepicker.h"

#include <QClipboard>
#include <QDir>
#include <QEventLoopLocker>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QMetaObject>
#include <QPointer>
#include <QSaveFile>
#include <QStandardPaths>
#include <QThread>
#include <QUrl>

#include <functional>

namespace {

// Run `work` on a worker thread while holding a QEventLoopLocker so in-flight
// encryption/decryption finishes cleanly even if the window closes.
template <typename Result, typename WorkFn, typename DoneFn>
void runInBackground(QObject *receiver, WorkFn work, DoneFn onDone) {
    auto locker = std::make_shared<QEventLoopLocker>();
    QPointer<QObject> guard(receiver);
    QThread *thread = QThread::create([work = std::move(work), onDone = std::move(onDone), guard, locker]() mutable {
        Result result = work();
        if (guard) {
            QMetaObject::invokeMethod(
                guard,
                [onDone = std::move(onDone), result = std::move(result), locker]() mutable {
                    onDone(std::move(result));
                },
                Qt::QueuedConnection
            );
        }
    });
    QObject::connect(thread, &QThread::finished, thread, &QObject::deleteLater);
    thread->start();
}

QString normalizeDroppedPath(const QString &urlOrPath) {
    const QString trimmed = urlOrPath.trimmed();
    if (trimmed.isEmpty())
        return {};
    const QUrl url(trimmed);
    if (url.isLocalFile())
        return url.toLocalFile();
    return trimmed;
}

QString defaultDocumentsOrHome() {
    const QString docs = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
    return (!docs.isEmpty() && QDir(docs).exists()) ? docs : QDir::homePath();
}

} // namespace

Backend::Backend(FilePicker *picker, QObject *parent)
    : QObject(parent)
    , m_picker(picker ? picker : new PortalFilePicker(this)) {
    AgeEngine::cleanupStaleStagedFiles();

    connect(m_picker, &FilePicker::fileSelected, this, &Backend::onFileSelected);
    connect(m_picker, &FilePicker::failed, this, &Backend::onFilePickerFailed);

    m_mnemonicTimer.setInterval(1000);
    connect(&m_mnemonicTimer, &QTimer::timeout, this, &Backend::onMnemonicTick);

    m_previewTimer.setInterval(1000);
    connect(&m_previewTimer, &QTimer::timeout, this, &Backend::onPreviewTick);

    m_sensitiveClipboardTimer.setSingleShot(true);
    connect(&m_sensitiveClipboardTimer, &QTimer::timeout, this, &Backend::onSensitiveClipboardTimeout);

    if (auto *app = QCoreApplication::instance()) {
        connect(app, &QCoreApplication::aboutToQuit, this, [this]() {
            wipeAllSensitiveData(false);
        });
    }

    refreshPlannedEncryptCipher();
    refreshBinaryStatus(true);
}

Backend::~Backend() {
    wipeAllSensitiveData(false);
}

void Backend::openInitialFile(const QString &path) {
    const QString resolved = QFileInfo(path).absoluteFilePath();
    if (!QFileInfo::exists(resolved) || QFileInfo(resolved).isDir())
        return;
    if (resolved.endsWith(".age") || resolved.endsWith(".age.asc") || AgeEngine::isEncryptedIdentityFile(resolved)) {
        setActivePage(1);
        applyDecryptInput(resolved);
    } else {
        setActivePage(0);
        setEncSourceMode(0);
        applyEncryptInput(resolved);
    }
}

void Backend::setActivePage(int page) {
    if (page < 0 || page > 2 || m_activePage == page)
        return;
    m_activePage = page;
    if (page != 1)
        clearDecryptedPreview(false);
    if (page != 0) {
        clearEncryptText(false);
        hideMnemonic(true);
    }
    clearStatus();
    emit activePageChanged();
}

void Backend::setBusy(bool busy) {
    if (m_busy == busy)
        return;
    m_busy = busy;
    if (m_busy && m_bannerMessage.isEmpty())
        showBanner(QStringLiteral("info"), tr("Running age…"));
    emit busyChanged();
}

void Backend::showBanner(const QString &kind, const QString &message) {
    m_bannerKind = kind;
    m_bannerMessage = message;
    emit bannerChanged();
}

void Backend::clearStatus() {
    if (m_bannerKind.isEmpty() && m_bannerMessage.isEmpty())
        return;
    m_bannerKind.clear();
    m_bannerMessage.clear();
    emit bannerChanged();
}

void Backend::refreshBinaryStatus(bool rediscover) {
    if (rediscover)
        m_binaries = BinaryPaths::discover();

    if (!m_binaries.age.isEmpty()) {
        const QString agePath = m_binaries.age;
        const QString resolved = QFileInfo(agePath).canonicalFilePath();
        m_ageVersion = tr("age ready");
        m_ageBinaryTooltip = QStringLiteral("Binary: %1\nResolved: %2").arg(agePath, resolved.isEmpty() ? agePath : resolved);
        emit binariesChanged();

        runInBackground<AgeResult>(
            this,
            [agePath]() { return AgeEngine::version(agePath); },
            [this, agePath, resolved](AgeResult res) {
                if (m_binaries.age != agePath || !res.ok || res.value.isEmpty())
                    return;
                m_ageVersion = QStringLiteral("age %1").arg(res.value);
                m_ageBinaryTooltip = QStringLiteral("age %1\nBinary: %2\nResolved: %3")
                                         .arg(res.value, agePath, resolved.isEmpty() ? agePath : resolved);
                emit binariesChanged();
            }
        );
    } else {
        m_ageVersion = tr("age missing");
        m_ageBinaryTooltip.clear();
        emit binariesChanged();
    }
}

// MARK: - Encrypt Properties & Actions

void Backend::setEncSourceMode(int mode) {
    if (mode < 0 || mode > 1 || m_encSourceMode == mode)
        return;
    m_encSourceMode = mode;
    if (m_encSourceMode == 1) {
        if (m_encOutputPath.isEmpty()) {
            const QString name = m_encArmor ? QStringLiteral("secret.txt.age.asc") : QStringLiteral("secret.txt.age");
            m_encOutputPath = QDir(defaultDocumentsOrHome()).filePath(name);
            m_encConfirmedOverwritePath.clear();
        }
    } else {
        clearEncryptText(false);
    }
    emit encryptStateChanged();
    refreshPlannedEncryptCipher();
}

void Backend::setEncInputPath(const QString &path) {
    if (m_encInputPath == path)
        return;
    m_encInputPath = path;
    emit encryptStateChanged();
}

void Backend::setEncPlaintext(const QString &text) {
    if (m_encPlaintext == text)
        return;
    m_encPlaintext = text;
    emit encryptStateChanged();
}

void Backend::setEncOutputPath(const QString &path) {
    if (m_encOutputPath == path)
        return;
    m_encOutputPath = path;
    if (AgeEngine::standardizeAbsolutePath(path) != m_encConfirmedOverwritePath)
        m_encConfirmedOverwritePath.clear();
    emit encryptStateChanged();
}

void Backend::setEncArmor(bool armor) {
    if (m_encArmor == armor)
        return;
    m_encArmor = armor;
    if (!m_encOutputPath.isEmpty()) {
        if (armor && m_encOutputPath.endsWith(".age")) {
            m_encOutputPath += QStringLiteral(".asc");
            m_encConfirmedOverwritePath.clear();
        } else if (!armor && m_encOutputPath.endsWith(".age.asc")) {
            m_encOutputPath.chop(4);
            m_encConfirmedOverwritePath.clear();
        }
    }
    emit encryptStateChanged();
    refreshPlannedEncryptCipher();
}

void Backend::setEncMethodMode(int mode) {
    if (mode < 0 || mode > 1 || m_encMethodMode == mode)
        return;
    m_encMethodMode = mode;
    if (m_encMethodMode == 0)
        hideMnemonic(true);
    emit encryptStateChanged();
    emit encryptPassphraseChanged();
    refreshPlannedEncryptCipher();
}

void Backend::setEncRecipientsFile(const QString &path) {
    if (m_encRecipientsFile == path)
        return;
    m_encRecipientsFile = path;
    emit encryptStateChanged();
    refreshPlannedEncryptCipher();
}

void Backend::setEncRecipientsText(const QString &text) {
    if (m_encRecipientsText == text)
        return;
    m_encRecipientsText = text;
    emit encryptStateChanged();
    refreshPlannedEncryptCipher();
}

void Backend::setEncPassphrase(const QString &pass) {
    if (m_encPassphrase == pass)
        return;
    m_encPassphrase = pass;
    m_encPassphraseIsGeneratedBip39 = false;
    m_encAssessment = PassphraseStrength::evaluate(m_encPassphrase, false);
    if (!encPassphraseMismatch() && m_bannerMessage == tr("Passphrases do not match."))
        clearStatus();
    emit encryptPassphraseChanged();
}

void Backend::setEncConfirmPassphrase(const QString &confirm) {
    if (m_encConfirmPassphrase == confirm)
        return;
    m_encConfirmPassphrase = confirm;
    if (!encPassphraseMismatch() && m_bannerMessage == tr("Passphrases do not match."))
        clearStatus();
    emit encryptPassphraseChanged();
}

bool Backend::encPassphraseMismatch() const {
    return !m_encConfirmPassphrase.isEmpty() && m_encPassphrase != m_encConfirmPassphrase;
}

bool Backend::encPassphraseReady() const {
    if (m_encMethodMode != 1)
        return true;
    return !m_encPassphrase.isEmpty() && m_encPassphrase == m_encConfirmPassphrase;
}

void Backend::setEncNoClipboard(bool disabled) {
    if (m_encNoClipboard == disabled)
        return;
    m_encNoClipboard = disabled;
    if (disabled)
        clearClipboardIfUnchanged();
    emit mnemonicChanged();
}

void Backend::retranslate() {
    refreshPlannedEncryptCipher();
    if (!m_binaries.age.isEmpty() && m_ageVersion == QStringLiteral("age ready"))
        m_ageVersion = tr("age ready");
    else if (m_binaries.age.isEmpty())
        m_ageVersion = tr("age missing");
    emit binariesChanged();
}

void Backend::refreshPlannedEncryptCipher() {
    m_encCipherInspected = false;
    m_encCipherReport = AgeEngine::describePlannedEncryption(
        m_encMethodMode == 1,
        m_encRecipientsText.split('\n'),
        m_encRecipientsFile,
        m_encArmor
    );
    if (m_encCipherReport.badgeTitle == QStringLiteral("Awaiting Key (PQ Default)")) {
        m_encCipherReport.badgeTitle = tr("Awaiting Key (PQ Default)");
        m_encCipherReport.keyWrappingDetail = tr("Select a Post-Quantum identity (age1pq1…) or generate one above");
    } else if (m_encCipherReport.badgeTitle == QStringLiteral("Post-Quantum Hybrid")) {
        m_encCipherReport.badgeTitle = tr("Post-Quantum Hybrid");
    } else if (m_encCipherReport.badgeTitle == QStringLiteral("Quantum-Safe Symmetric")) {
        m_encCipherReport.badgeTitle = tr("Quantum-Safe Symmetric");
    } else if (m_encCipherReport.badgeTitle == QStringLiteral("Legacy Classic X25519")) {
        m_encCipherReport.badgeTitle = tr("Legacy Classic X25519");
    } else if (m_encCipherReport.badgeTitle == QStringLiteral("Mixed (Legacy Key Present)")) {
        m_encCipherReport.badgeTitle = tr("Mixed (Legacy Key Present)");
    } else if (m_encCipherReport.badgeTitle == QStringLiteral("Encrypted / Unclassified Key File")) {
        m_encCipherReport.badgeTitle = tr("Encrypted / Unclassified Key File");
    }
    emit encCipherChanged();
}

void Backend::applyEncryptInput(const QString &path) {
    m_encInputPath = path;
    const QString suffix = m_encArmor ? QStringLiteral(".age.asc") : QStringLiteral(".age");
    m_encOutputPath = path + suffix;
    m_encConfirmedOverwritePath.clear();
    emit encryptStateChanged();
    refreshPlannedEncryptCipher();
    clearStatus();
}

void Backend::browseEncryptInput() {
    m_picker->openFile(QStringLiteral("encInput"), tr("Choose File to Encrypt"), defaultDocumentsOrHome());
}

void Backend::setEncryptInputFromDrop(const QString &urlOrPath) {
    const QString path = normalizeDroppedPath(urlOrPath);
    if (!path.isEmpty() && QFileInfo::exists(path) && !QFileInfo(path).isDir())
        applyEncryptInput(path);
}

void Backend::browseEncryptOutput() {
    const QString defaultName = m_encArmor ? QStringLiteral("encrypted.age.asc") : QStringLiteral("encrypted.age");
    const QString suggested = m_encOutputPath.isEmpty()
                                  ? QDir(defaultDocumentsOrHome()).filePath(defaultName)
                                  : m_encOutputPath;
    m_picker->saveFile(QStringLiteral("encOutput"), tr("Save Encrypted File"), suggested);
}

void Backend::browseRecipientsFile() {
    m_picker->openFile(QStringLiteral("encRecipients"), tr("Choose Identity or Recipients File"), defaultDocumentsOrHome());
}

void Backend::quickCreatePQKey() {
    if (m_binaries.ageKeygen.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Could not find age-keygen. Install age or locate the binary."));
        return;
    }
    m_picker->saveFile(QStringLiteral("quickPQKey"), tr("Create Post-Quantum Identity Key (0600)"),
                       QDir(defaultDocumentsOrHome()).filePath(QStringLiteral("pq-key.txt")));
}

void Backend::pasteIntoEncryptText() {
    if (auto *cb = QGuiApplication::clipboard()) {
        const QString text = cb->text();
        if (!text.isEmpty())
            setEncPlaintext(m_encPlaintext + text);
    }
}

void Backend::clearEncryptText(bool announce) {
    if (!m_encPlaintext.isEmpty()) {
        m_encPlaintext.fill(QChar(0));
        m_encPlaintext.clear();
        emit encryptStateChanged();
    }
    if (announce)
        showBanner(QStringLiteral("success"), tr("Plaintext buffer cleared from memory."));
}

void Backend::generateBip39() {
    const Bip39Result res = Bip39Generator::generate24WordIndices();
    if (!res.ok) {
        showBanner(QStringLiteral("error"), res.errorMessage);
        return;
    }
    presentGeneratedBip39(res.indices, m_encNoClipboard, QStringLiteral("OS CSPRNG (mlock 256-bit)"));
}

QVariantMap Backend::evaluateDiceRolls(const QString &rolls) const {
    const DiceRollStats stats = Bip39Generator::diceRollStats(rolls);
    return {
        {QStringLiteral("validRolls"), stats.validRolls},
        {QStringLiteral("invalidCount"), stats.invalidCount},
        {QStringLiteral("estimatedBits"), static_cast<int>(stats.estimatedBits)},
        {QStringLiteral("minimumRolls"), Bip39Generator::kMinimumDiceRolls},
        {QStringLiteral("ready"), stats.invalidCount == 0 && stats.validRolls >= Bip39Generator::kMinimumDiceRolls},
    };
}

QStringList Backend::activeNetworkInterfaces() const {
    return AgeEngine::activeNetworkInterfaces();
}

void Backend::generateBip39FromDice(const QString &rolls, bool mixWithOS, bool displayOnly) {
    const Bip39Result res = Bip39Generator::generate24WordIndicesFromDice(rolls, mixWithOS);
    if (!res.ok) {
        showBanner(QStringLiteral("error"), res.errorMessage);
        return;
    }
    const QString label = mixWithOS
                              ? QStringLiteral("Dice + OS CSPRNG (256-bit)")
                              : QStringLiteral("Pure Dice SHA-256 (deterministic)");
    presentGeneratedBip39(res.indices, displayOnly, label);
}

void Backend::presentGeneratedBip39(const QList<int> &indices, bool displayOnly, const QString &sourceLabel) {
    const QString phrase = Bip39Generator::joinPhrase(indices);
    m_encPassphrase = phrase;
    m_encConfirmPassphrase = phrase;
    m_encPassphraseIsGeneratedBip39 = true;
    m_encAssessment = PassphraseStrength::evaluate(phrase, true);
    m_encMnemonicIndices = indices;
    m_encNoClipboard = displayOnly;
    m_encMnemonicSourceLabel = sourceLabel;
    m_encMnemonicGrid = Bip39Generator::formatWalletGrid(indices);
    m_encMnemonicVisible = true;
    m_encMnemonicRemaining = 90;
    m_encMnemonicCountdownText = tr("%1 · Auto-hides in %2s").arg(sourceLabel).arg(m_encMnemonicRemaining);

    const QStringList ifaces = AgeEngine::activeNetworkInterfaces();
    if (ifaces.isEmpty()) {
        m_encMnemonicNetworkWarning.clear();
    } else {
        m_encMnemonicNetworkWarning = tr("Network active (%1) — disconnect before generating a high-value seed.")
                                          .arg(ifaces.join(QStringLiteral(", ")));
    }

    m_mnemonicTimer.start();
    emit encryptPassphraseChanged();
    emit mnemonicChanged();

    showBanner(QStringLiteral("success"),
               displayOnly
                   ? tr("Generated 24-word BIP-39 phrase (display only). Record all 24 words before encrypting.")
                   : tr("Generated 24-word BIP-39 phrase. Record all 24 words before encrypting."));
}

void Backend::onMnemonicTick() {
    --m_encMnemonicRemaining;
    if (m_encMnemonicRemaining <= 0) {
        hideMnemonic(false);
        showBanner(QStringLiteral("success"), tr("24-word recovery display hidden (passphrase remains armed for encryption)."));
    } else {
        m_encMnemonicCountdownText = tr("%1 · Auto-hides in %2s").arg(m_encMnemonicSourceLabel).arg(m_encMnemonicRemaining);
        emit mnemonicChanged();
    }
}

void Backend::copyMnemonic() {
    if (m_encNoClipboard || m_encMnemonicIndices.isEmpty())
        return;
    const QString phrase = Bip39Generator::joinPhrase(m_encMnemonicIndices);
    if (auto *cb = QGuiApplication::clipboard()) {
        cb->setText(phrase);
        m_sensitiveClipboardText = phrase;
        m_sensitiveClipboardTimer.start(60000);
        showBanner(QStringLiteral("success"), tr("Copied 24-word passphrase to clipboard (auto-clears in 60s)."));
    }
}

void Backend::onSensitiveClipboardTimeout() {
    clearClipboardIfUnchanged();
}

void Backend::clearClipboardIfUnchanged() {
    m_sensitiveClipboardTimer.stop();
    if (!m_sensitiveClipboardText.isEmpty()) {
        if (auto *cb = QGuiApplication::clipboard()) {
            if (cb->text() == m_sensitiveClipboardText)
                cb->clear();
        }
        m_sensitiveClipboardText.fill(QChar(0));
        m_sensitiveClipboardText.clear();
    }
}

void Backend::hideMnemonic(bool clearFieldsToo) {
    m_mnemonicTimer.stop();
    m_encMnemonicRemaining = 0;
    m_encMnemonicIndices.clear();
    m_encMnemonicGrid.fill(QChar(0));
    m_encMnemonicGrid.clear();
    m_encMnemonicCountdownText.clear();
    m_encMnemonicNetworkWarning.clear();
    m_encMnemonicVisible = false;
    emit mnemonicChanged();

    if (clearFieldsToo) {
        m_encPassphrase.fill(QChar(0));
        m_encPassphrase.clear();
        m_encConfirmPassphrase.fill(QChar(0));
        m_encConfirmPassphrase.clear();
        m_encPassphraseIsGeneratedBip39 = false;
        m_encAssessment = PassphraseAssessment{};
        emit encryptPassphraseChanged();
    }
}

bool Backend::isOverwriteApproved(const QString &outputPath, const QString &confirmedPath) const {
    if (confirmedPath.isEmpty())
        return false;
    const QString resolved = AgeEngine::standardizeAbsolutePath(outputPath);
    return !resolved.isEmpty() && resolved == confirmedPath;
}

void Backend::encryptClicked() {
    if (m_busy)
        return;
    const bool approved = isOverwriteApproved(m_encOutputPath, m_encConfirmedOverwritePath);
    runEncrypt(approved, false, {});
}

void Backend::confirmEncryptOverwrite() {
    m_encConfirmedOverwritePath = AgeEngine::standardizeAbsolutePath(m_pendingOverwritePath);
    m_pendingOverwritePath.clear();
    if (m_encMethodMode == 1) {
        showBanner(QStringLiteral("error"),
                   tr("File exists. Re-enter passphrase and click Encrypt to overwrite '%1'.")
                       .arg(QFileInfo(m_encConfirmedOverwritePath).fileName()));
    } else {
        runEncrypt(true, true, {});
    }
}

void Backend::confirmEncryptWeakPassphrase() {
    const bool approved = isOverwriteApproved(m_encOutputPath, m_encConfirmedOverwritePath);
    runEncrypt(approved, true, {});
}

void Backend::submitEncryptIdentityPassphrase(const QString &passphrase) {
    if (passphrase.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Key file passphrase cannot be empty."));
        return;
    }
    const bool approved = isOverwriteApproved(m_encOutputPath, m_encConfirmedOverwritePath);
    runEncrypt(approved, true, passphrase);
}

void Backend::runEncrypt(bool allowOverwrite, bool skipWeakWarning, const QString &identityPassphrase) {
    if (m_binaries.age.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Could not find age. Install age or locate the binary."));
        return;
    }

    const bool isTextMode = (m_encSourceMode == 1);
    const bool isPassphrase = (m_encMethodMode == 1);
    const bool armor = m_encArmor;
    const QString pass = m_encPassphrase;
    const QString confirm = m_encConfirmPassphrase;

    if (isPassphrase && pass != confirm) {
        showBanner(QStringLiteral("error"), tr("Passphrases do not match."));
        return;
    }

    if (isPassphrase && !skipWeakWarning && !pass.isEmpty()) {
        const PassphraseAssessment assessment = PassphraseStrength::evaluate(pass, m_encPassphraseIsGeneratedBip39);
        if (assessment.tier == PassphraseAssessment::Tier::Weak) {
            emit askWeakPassphrase(QStringLiteral("encrypt"), assessment.detail);
            return;
        }
    }

    const QString inputPath = m_encInputPath;
    const QString plaintext = m_encPlaintext;
    const QString outputPath = m_encOutputPath;
    const QStringList recipients = m_encRecipientsText.split('\n');
    const QString recipientsFile = m_encRecipientsFile;

    if (!isPassphrase && !recipientsFile.isEmpty() && identityPassphrase.isEmpty()
        && AgeEngine::isEncryptedIdentityFile(recipientsFile)) {
        emit askEncryptedIdentityPassphrase(
            QStringLiteral("encrypt"),
            QFileInfo(recipientsFile).fileName(),
            tr("encrypt to its public key")
        );
        return;
    }

    // Clear passphrase fields immediately before spawning age.
    m_encPassphrase.fill(QChar(0));
    m_encPassphrase.clear();
    m_encConfirmPassphrase.fill(QChar(0));
    m_encConfirmPassphrase.clear();
    m_encPassphraseIsGeneratedBip39 = false;
    m_encAssessment = PassphraseAssessment{};
    emit encryptPassphraseChanged();
    hideMnemonic(false);

    clearStatus();
    setBusy(true);

    const QString agePath = m_binaries.age;
    const QString inspectPath = m_binaries.ageInspect;

    struct EncryptDone {
        AgeResult op;
        std::optional<EncryptionCipherReport> inspected;
    };

    runInBackground<EncryptDone>(
        this,
        [=]() -> EncryptDone {
            AgeResult op;
            if (isTextMode) {
                op = isPassphrase
                         ? AgeEngine::encryptTextWithPassphrase(agePath, plaintext, outputPath, pass, armor, allowOverwrite)
                         : AgeEngine::encryptTextWithRecipients(agePath, plaintext, outputPath, recipients, recipientsFile,
                                                                identityPassphrase, armor, allowOverwrite);
            } else {
                op = isPassphrase
                         ? AgeEngine::encryptWithPassphrase(agePath, inputPath, outputPath, pass, armor, allowOverwrite)
                         : AgeEngine::encryptWithRecipients(agePath, inputPath, outputPath, recipients, recipientsFile,
                                                            identityPassphrase, armor, allowOverwrite);
            }
            std::optional<EncryptionCipherReport> report;
            if (op.ok)
                report = AgeEngine::inspectEncryptedFile(outputPath, inspectPath);
            return {std::move(op), std::move(report)};
        },
        [this, isTextMode, outputPath](EncryptDone done) {
            setBusy(false);
            if (!done.op.ok) {
                if (done.op.outputAlreadyExists) {
                    m_pendingOverwritePath = done.op.existingOutputPath;
                    emit askOverwrite(QStringLiteral("encrypt"), done.op.existingOutputPath);
                } else {
                    showBanner(QStringLiteral("error"), done.op.errorMessage);
                }
                return;
            }

            if (isTextMode)
                clearEncryptText(false);
            m_encConfirmedOverwritePath.clear();

            if (done.inspected.has_value()) {
                m_encCipherInspected = true;
                m_encCipherReport = *done.inspected;
                emit encCipherChanged();
                showBanner(QStringLiteral("success"),
                           tr("Encrypted (%1: %2 + ChaCha20-Poly1305) → %3")
                               .arg(done.inspected->badgeTitle,
                                    done.inspected->stanzaTypes.join(QStringLiteral(", ")),
                                    outputPath));
            } else {
                showBanner(QStringLiteral("success"), tr("Encrypted to %1").arg(outputPath));
            }
        }
    );
}

// MARK: - Decrypt Properties & Actions

void Backend::setDecDestinationMode(int mode) {
    if (mode < 0 || mode > 1 || m_decDestinationMode == mode)
        return;
    m_decDestinationMode = mode;
    if (m_decDestinationMode != 0)
        clearDecryptedPreview(false);
    emit decryptStateChanged();
}

void Backend::setDecInputPath(const QString &path) {
    if (m_decInputPath == path)
        return;
    m_decInputPath = path;
    emit decryptStateChanged();
}

void Backend::setDecOutputPath(const QString &path) {
    if (m_decOutputPath == path)
        return;
    m_decOutputPath = path;
    if (AgeEngine::standardizeAbsolutePath(path) != m_decConfirmedOverwritePath)
        m_decConfirmedOverwritePath.clear();
    emit decryptStateChanged();
}

void Backend::setDecMethodMode(int mode) {
    if (mode < 0 || mode > 1 || m_decMethodMode == mode)
        return;
    m_decMethodMode = mode;
    emit decryptStateChanged();
}

void Backend::setDecIdentityPath(const QString &path) {
    if (m_decIdentityPath == path)
        return;
    m_decIdentityPath = path;
    emit decryptStateChanged();
}

void Backend::setDecPassphrase(const QString &pass) {
    if (m_decPassphrase == pass)
        return;
    m_decPassphrase = pass;
    emit decryptStateChanged();
}

void Backend::setDecPreviewText(const QString &text) {
    if (m_decPreviewText == text)
        return;
    m_decPreviewText = text;
    if (m_decEditingRam) {
        m_decRemainingSeconds = 180;
        m_decCountdownText = tr("Editing in RAM · Auto-clears in %1s idle").arg(m_decRemainingSeconds);
    }
    emit previewChanged();
}

void Backend::applyDecryptInput(const QString &path) {
    m_decInputPath = path;
    if (path.endsWith(".age.asc"))
        m_decOutputPath = path.left(path.size() - 8);
    else if (path.endsWith(".age"))
        m_decOutputPath = path.left(path.size() - 4);
    else
        m_decOutputPath = path + QStringLiteral(".decrypted");

    m_decConfirmedOverwritePath.clear();
    m_lastInspectedPath.clear();
    m_lastInspectedReport.reset();
    m_decCipherVisible = false;
    emit decryptStateChanged();
    emit decCipherChanged();
    clearStatus();

    inspectDecryptInputAsync(path);
}

void Backend::inspectDecryptInputAsync(const QString &path) {
    const quint64 epoch = ++m_decryptInspectEpoch;
    const QString resolved = AgeEngine::standardizeAbsolutePath(path);
    const QString inspectPath = m_binaries.ageInspect;
    if (resolved.isEmpty() || inspectPath.isEmpty())
        return;

    runInBackground<std::optional<EncryptionCipherReport>>(
        this,
        [resolved, inspectPath]() { return AgeEngine::inspectEncryptedFile(resolved, inspectPath); },
        [this, epoch, resolved](std::optional<EncryptionCipherReport> report) {
            if (epoch != m_decryptInspectEpoch)
                return;
            if (report.has_value()) {
                m_lastInspectedPath = resolved;
                m_lastInspectedReport = report;
                m_decCipherReport = *report;
                m_decCipherVisible = true;
                emit decCipherChanged();

                const int targetMethod = (report->stanzaTypes == QStringList{QStringLiteral("scrypt")}) ? 1 : 0;
                if (m_decMethodMode != targetMethod) {
                    m_decMethodMode = targetMethod;
                    emit decryptStateChanged();
                }
            } else {
                m_decCipherVisible = false;
                emit decCipherChanged();
            }
        }
    );
}

void Backend::browseDecryptInput() {
    m_picker->openFile(QStringLiteral("decInput"), tr("Choose Encrypted File"), defaultDocumentsOrHome());
}

void Backend::setDecryptInputFromDrop(const QString &urlOrPath) {
    const QString path = normalizeDroppedPath(urlOrPath);
    if (!path.isEmpty() && QFileInfo::exists(path) && !QFileInfo(path).isDir())
        applyDecryptInput(path);
}

void Backend::browseDecryptOutput() {
    const QString suggested = m_decOutputPath.isEmpty()
                                  ? QDir(defaultDocumentsOrHome()).filePath(QStringLiteral("decrypted"))
                                  : m_decOutputPath;
    m_picker->saveFile(QStringLiteral("decOutput"), tr("Save Decrypted File"), suggested);
}

void Backend::browseIdentityFile() {
    m_picker->openFile(QStringLiteral("decIdentity"), tr("Choose Identity (Key) File"), defaultDocumentsOrHome());
}

void Backend::decryptClicked() {
    if (m_busy)
        return;
    const bool approved = isOverwriteApproved(m_decOutputPath, m_decConfirmedOverwritePath);
    runDecrypt(approved, {});
}

void Backend::confirmDecryptOverwrite() {
    m_decConfirmedOverwritePath = AgeEngine::standardizeAbsolutePath(m_pendingOverwritePath);
    m_pendingOverwritePath.clear();
    if (m_decMethodMode == 1) {
        showBanner(QStringLiteral("error"),
                   tr("File exists. Re-enter passphrase and click Decrypt to File to overwrite '%1'.")
                       .arg(QFileInfo(m_decConfirmedOverwritePath).fileName()));
    } else {
        runDecrypt(true, {});
    }
}

void Backend::submitDecryptIdentityPassphrase(const QString &passphrase) {
    if (passphrase.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Key file passphrase cannot be empty."));
        return;
    }
    const bool approved = isOverwriteApproved(m_decOutputPath, m_decConfirmedOverwritePath);
    runDecrypt(approved, passphrase);
}

void Backend::runDecrypt(bool allowOverwrite, const QString &identityPassphrase) {
    if (m_binaries.age.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Could not find age. Install age or locate the binary."));
        return;
    }

    const bool viewInMemory = (m_decDestinationMode == 0);
    const bool isPassphrase = (m_decMethodMode == 1);
    const QString pass = m_decPassphrase;
    const QString identityPath = m_decIdentityPath;
    const QString inputPath = m_decInputPath;
    const QString outputPath = m_decOutputPath;

    const std::optional<EncryptionCipherReport> cachedReport =
        (AgeEngine::standardizeAbsolutePath(inputPath) == m_lastInspectedPath) ? m_lastInspectedReport : std::nullopt;
    const bool identityIsEncrypted = !isPassphrase && AgeEngine::isEncryptedIdentityFile(identityPath);

    if (identityIsEncrypted && identityPassphrase.isEmpty()) {
        emit askEncryptedIdentityPassphrase(
            QStringLiteral("decrypt"),
            QFileInfo(identityPath).fileName(),
            tr("decrypt with it")
        );
        return;
    }

    m_decPassphrase.fill(QChar(0));
    m_decPassphrase.clear();
    emit decryptStateChanged();

    clearDecryptedPreview(false);
    const quint64 previewEpoch = m_decryptPreviewEpoch;

    clearStatus();
    setBusy(true);

    const QString agePath = m_binaries.age;

    runInBackground<AgeResult>(
        this,
        [=]() -> AgeResult {
            if (viewInMemory) {
                return isPassphrase
                           ? AgeEngine::decryptToMemoryWithPassphrase(agePath, inputPath, pass)
                           : AgeEngine::decryptToMemoryWithIdentity(agePath, inputPath, identityPath, identityPassphrase);
            }
            return isPassphrase
                       ? AgeEngine::decryptWithPassphrase(agePath, inputPath, outputPath, pass, allowOverwrite)
                       : AgeEngine::decryptWithIdentity(agePath, inputPath, outputPath, identityPath, identityPassphrase, allowOverwrite);
        },
        [this, viewInMemory, isPassphrase, pass, identityPath, identityIsEncrypted, inputPath, cachedReport, previewEpoch](AgeResult res) {
            setBusy(false);
            if (!res.ok) {
                if (res.outputAlreadyExists) {
                    m_decOutputPath = res.existingOutputPath;
                    emit decryptStateChanged();
                    m_pendingOverwritePath = res.existingOutputPath;
                    emit askOverwrite(QStringLiteral("decrypt"), res.existingOutputPath);
                } else {
                    showBanner(QStringLiteral("error"), res.errorMessage);
                }
                return;
            }

            if (viewInMemory) {
                if (previewEpoch != m_decryptPreviewEpoch || m_activePage != 1)
                    return;
                RamPreviewSession session;
                session.sourceFilePath = AgeEngine::standardizeAbsolutePath(inputPath);
                if (session.sourceFilePath.isEmpty())
                    session.sourceFilePath = inputPath;
                session.isArmored = cachedReport.has_value() ? cachedReport->isArmored : inputPath.endsWith(".asc");
                session.stanzaCount = cachedReport.has_value() ? cachedReport->stanzaCount : 1;
                session.unlockedWithPassphrase = isPassphrase;
                if (!isPassphrase) {
                    session.identityKeyPath = AgeEngine::standardizeAbsolutePath(identityPath);
                    if (session.identityKeyPath.isEmpty())
                        session.identityKeyPath = identityPath;
                }
                session.identityIsEncrypted = identityIsEncrypted;
                if (isPassphrase) {
                    auto digest = std::make_shared<EphemeralPassphraseDigest>();
                    if (digest->init(pass))
                        session.passphraseDigest = std::move(digest);
                }
                showDecryptedPreview(res.value, session);
                showBanner(QStringLiteral("success"),
                           tr("Unlocked in RAM preview — nothing written to disk. Click Edit to modify and re-encrypt."));
            } else {
                m_decOutputPath = res.value;
                m_decConfirmedOverwritePath.clear();
                emit decryptStateChanged();
                showBanner(QStringLiteral("success"), tr("Decrypted (mode 0600) to %1").arg(res.value));
            }
        }
    );
}

void Backend::showDecryptedPreview(const QString &text, const RamPreviewSession &session) {
    m_previewTimer.stop();
    if (m_ramSession.has_value() && m_ramSession->passphraseDigest)
        m_ramSession->passphraseDigest->wipe();

    m_ramSession = session;
    m_originalRamPreviewText = text;
    m_decPreviewText = text;
    m_decEditingRam = false;
    m_decPreviewVisible = true;
    m_decRemainingSeconds = 60;
    m_decCountdownText = tr("Preview auto-clears in %1s").arg(m_decRemainingSeconds);
    m_previewTimer.start();
    emit previewChanged();
}

void Backend::onPreviewTick() {
    --m_decRemainingSeconds;
    if (m_decRemainingSeconds <= 0) {
        const bool wasEditing = m_decEditingRam;
        clearDecryptedPreview(false);
        showBanner(QStringLiteral("success"),
                   wasEditing
                       ? tr("RAM editor auto-cleared after inactivity (unsaved edits discarded).")
                       : tr("Decrypted preview auto-cleared after 60s."));
    } else {
        m_decCountdownText = m_decEditingRam
                                 ? tr("Editing in RAM · Auto-clears in %1s idle").arg(m_decRemainingSeconds)
                                 : tr("Preview auto-clears in %1s").arg(m_decRemainingSeconds);
        emit previewChanged();
    }
}

void Backend::clearDecryptedPreview(bool announce) {
    ++m_decryptPreviewEpoch;
    m_previewTimer.stop();
    m_decRemainingSeconds = 0;
    if (m_ramSession.has_value() && m_ramSession->passphraseDigest)
        m_ramSession->passphraseDigest->wipe();
    m_ramSession.reset();
    m_originalRamPreviewText.fill(QChar(0));
    m_originalRamPreviewText.clear();
    m_decPreviewText.fill(QChar(0));
    m_decPreviewText.clear();
    m_pendingRamCandidatePassphrase.fill(QChar(0));
    m_pendingRamCandidatePassphrase.clear();
    m_decEditingRam = false;
    m_decCountdownText.clear();
    m_decPreviewVisible = false;
    emit previewChanged();
    if (announce)
        showBanner(QStringLiteral("success"), tr("Decrypted preview cleared."));
}

void Backend::enterRamEditMode() {
    if (!m_ramSession.has_value() || m_busy)
        return;
    m_decEditingRam = true;
    m_decRemainingSeconds = 180;
    m_decCountdownText = tr("Editing in RAM · Auto-clears in %1s idle").arg(m_decRemainingSeconds);
    emit previewChanged();
}

void Backend::discardRamEdits() {
    if (m_busy)
        return;
    m_decPreviewText = m_originalRamPreviewText;
    m_decEditingRam = false;
    m_decRemainingSeconds = 60;
    m_decCountdownText = tr("Preview auto-clears in %1s").arg(m_decRemainingSeconds);
    emit previewChanged();
}

void Backend::saveEditedRamClicked() {
    if (!m_ramSession.has_value() || m_busy)
        return;
    const RamPreviewSession &session = *m_ramSession;
    const QString filename = QFileInfo(session.sourceFilePath).fileName();

    if (!session.unlockedWithPassphrase) {
        if (session.stanzaCount > 1) {
            emit askMultiRecipientWarning(session.stanzaCount, filename);
            return;
        }
        if (session.identityIsEncrypted) {
            emit askEncryptedIdentityPassphrase(
                QStringLiteral("ramEdit"),
                QFileInfo(session.identityKeyPath).fileName(),
                tr("re-encrypt in place")
            );
            return;
        }
        performSaveEditedRam(session, m_decPreviewText, {});
    } else {
        emit askReenterPassphraseForSave(filename);
    }
}

void Backend::confirmMultiRecipientReencrypt() {
    if (!m_ramSession.has_value() || m_busy)
        return;
    const RamPreviewSession &session = *m_ramSession;
    if (session.identityIsEncrypted) {
        emit askEncryptedIdentityPassphrase(
            QStringLiteral("ramEdit"),
            QFileInfo(session.identityKeyPath).fileName(),
            tr("re-encrypt in place")
        );
        return;
    }
    performSaveEditedRam(session, m_decPreviewText, {});
}

void Backend::submitRamEditIdentityPassphrase(const QString &passphrase) {
    if (!m_ramSession.has_value() || m_busy)
        return;
    if (passphrase.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Key file passphrase cannot be empty."));
        return;
    }
    performSaveEditedRam(*m_ramSession, m_decPreviewText, passphrase);
}

void Backend::submitRamEditPassphrase(const QString &passphrase) {
    if (!m_ramSession.has_value() || m_busy)
        return;
    if (passphrase.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Passphrase cannot be empty."));
        m_decRemainingSeconds = 180;
        return;
    }
    const RamPreviewSession &session = *m_ramSession;
    if (session.passphraseDigest && session.passphraseDigest->matches(passphrase)) {
        performSaveEditedRam(session, m_decPreviewText, passphrase);
    } else {
        m_pendingRamCandidatePassphrase = passphrase;
        emit askPassphraseMismatchForSave(QFileInfo(session.sourceFilePath).fileName());
    }
}

void Backend::confirmNewRamEditPassphrase(const QString &confirmPassphrase) {
    if (!m_ramSession.has_value() || m_busy)
        return;
    if (confirmPassphrase.isEmpty()) {
        const PassphraseAssessment assessment = PassphraseStrength::evaluate(m_pendingRamCandidatePassphrase, false);
        const QString warn = (assessment.tier == PassphraseAssessment::Tier::Weak) ? assessment.detail : QString();
        emit askConfirmNewPassphraseForSave(QFileInfo(m_ramSession->sourceFilePath).fileName(), warn);
        return;
    }
    if (confirmPassphrase != m_pendingRamCandidatePassphrase) {
        m_pendingRamCandidatePassphrase.fill(QChar(0));
        m_pendingRamCandidatePassphrase.clear();
        showBanner(QStringLiteral("error"), tr("New passphrase confirmation did not match. Changes were not saved."));
        m_decRemainingSeconds = 180;
        return;
    }
    const QString pass = m_pendingRamCandidatePassphrase;
    m_pendingRamCandidatePassphrase.fill(QChar(0));
    m_pendingRamCandidatePassphrase.clear();
    performSaveEditedRam(*m_ramSession, m_decPreviewText, pass);
}

void Backend::performSaveEditedRam(const RamPreviewSession &session, const QString &updatedText, const QString &passphrase) {
    if (m_binaries.age.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Could not find age. Install age or locate the binary."));
        return;
    }
    clearStatus();
    setBusy(true);

    const QString agePath = m_binaries.age;
    const QString inspectPath = m_binaries.ageInspect;

    struct SaveDone {
        AgeResult op;
        std::optional<EncryptionCipherReport> inspected;
    };

    runInBackground<SaveDone>(
        this,
        [=]() -> SaveDone {
            AgeResult op;
            if (session.unlockedWithPassphrase) {
                op = AgeEngine::encryptTextWithPassphrase(
                    agePath, updatedText, session.sourceFilePath, passphrase, session.isArmored, true
                );
            } else {
                op = AgeEngine::encryptTextWithRecipients(
                    agePath, updatedText, session.sourceFilePath, {}, session.identityKeyPath,
                    session.identityIsEncrypted ? passphrase : QString(), session.isArmored, true
                );
            }
            std::optional<EncryptionCipherReport> report;
            if (op.ok)
                report = AgeEngine::inspectEncryptedFile(session.sourceFilePath, inspectPath);
            return {std::move(op), std::move(report)};
        },
        [this, sourcePath = session.sourceFilePath](SaveDone done) {
            setBusy(false);
            if (!done.op.ok) {
                showBanner(QStringLiteral("error"), done.op.errorMessage);
                return;
            }
            clearDecryptedPreview(false);
            if (done.inspected.has_value() && AgeEngine::standardizeAbsolutePath(m_decInputPath) == sourcePath) {
                m_lastInspectedPath = sourcePath;
                m_lastInspectedReport = done.inspected;
                m_decCipherReport = *done.inspected;
                m_decCipherVisible = true;
                emit decCipherChanged();
            }
            showBanner(QStringLiteral("success"),
                       tr("Saved and atomically re-encrypted '%1' in place. RAM preview cleared.")
                           .arg(QFileInfo(sourcePath).fileName()));
        }
    );
}

// MARK: - Keychain Properties & Actions

void Backend::setKeyAlgorithmMode(int mode) {
    if (mode < 0 || mode > 1 || m_keyAlgorithmMode == mode)
        return;
    m_keyAlgorithmMode = mode;
    emit keychainChanged();
}

void Backend::createProtectedKeypairClicked() {
    if (m_busy)
        return;
    if (m_binaries.age.isEmpty() || m_binaries.ageKeygen.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Both age and age-keygen are required to create a protected keypair."));
        return;
    }
    m_picker->openDirectory(QStringLiteral("protectedKeyDir"), tr("Choose Folder for Your SalvAge Keys"), defaultDocumentsOrHome());
}

void Backend::confirmProtectedKeypairOverwrite() {
    m_pendingProtectedKeyOverwrite = true;
    const QString prefix = (m_keyAlgorithmMode == 0) ? QStringLiteral("pq") : QStringLiteral("classic");
    emit askProtectedKeypairPassphrase(prefix + QStringLiteral("-key-encrypted.age"));
}

void Backend::submitProtectedKeypairPassphrase(const QString &passphrase, const QString &confirmPassphrase, bool allowWeak) {
    if (passphrase.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Passphrase cannot be empty."));
        return;
    }
    if (passphrase != confirmPassphrase) {
        showBanner(QStringLiteral("error"), tr("Passphrases do not match."));
        return;
    }
    if (!allowWeak) {
        const PassphraseAssessment assessment = PassphraseStrength::evaluate(passphrase, false);
        if (assessment.tier == PassphraseAssessment::Tier::Weak) {
            m_pendingProtectedKeyPassphrase = passphrase;
            emit askWeakPassphrase(QStringLiteral("protectedKey"), assessment.detail);
            return;
        }
    }
    const QString passToUse = passphrase.isEmpty() ? m_pendingProtectedKeyPassphrase : passphrase;
    m_pendingProtectedKeyPassphrase.fill(QChar(0));
    m_pendingProtectedKeyPassphrase.clear();
    runProtectedKeypair(m_pendingProtectedKeyDir, passToUse, m_pendingProtectedKeyOverwrite);
}

void Backend::runProtectedKeypair(const QString &dirPath, const QString &passphrase, bool allowOverwrite) {
    const KeyAlgorithm algo = (m_keyAlgorithmMode == 0) ? KeyAlgorithm::PostQuantumHybrid : KeyAlgorithm::ClassicX25519;
    const QString prefix = (algo == KeyAlgorithm::PostQuantumHybrid) ? QStringLiteral("pq") : QStringLiteral("classic");
    const QString pubName = prefix + QStringLiteral("-public.txt");
    const QString encKeyName = prefix + QStringLiteral("-key-encrypted.age");

    clearStatus();
    setBusy(true);
    const QString agePath = m_binaries.age;
    const QString keygenPath = m_binaries.ageKeygen;

    runInBackground<ProtectedKeypairOpResult>(
        this,
        [=]() { return AgeEngine::generateProtectedKeypair(agePath, keygenPath, dirPath, passphrase, algo, allowOverwrite); },
        [this, dirPath, pubName, encKeyName](ProtectedKeypairOpResult res) {
            setBusy(false);
            if (!res.ok) {
                showBanner(QStringLiteral("error"), res.errorMessage);
                return;
            }
            const bool isPQ = res.result.publicKey.startsWith("age1pq1");
            m_lastGeneratedKeyFilePath = res.result.publicKeyPath;
            m_generatedKeyIsPQ = isPQ;
            m_generatedKeyInfo = isPQ
                                     ? tr("Protected PQ Vault · %1 + %2 in %3").arg(pubName, encKeyName, dirPath)
                                     : tr("Protected Classic Vault · %1 + %2 in %3").arg(pubName, encKeyName, dirPath);
            m_generatedPubKey = res.result.publicKey;
            m_canUseGeneratedInEncrypt = false;
            emit keychainChanged();

            // Pre-wire Encrypt (cleartext public key) and Decrypt (encrypted private key).
            m_encRecipientsFile = res.result.publicKeyPath;
            m_encMethodMode = 0;
            emit encryptStateChanged();
            refreshPlannedEncryptCipher();

            m_decIdentityPath = res.result.encryptedPrivateKeyPath;
            m_decMethodMode = 0;
            emit decryptStateChanged();

            showBanner(QStringLiteral("success"),
                       tr("Saved %1 & %2 (zero plaintext key written). Encrypt & Decrypt are ready.")
                           .arg(pubName, encKeyName));
        }
    );
}

void Backend::generateRawKeyClicked() {
    if (m_busy)
        return;
    if (m_binaries.ageKeygen.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Could not find age-keygen. Install age or locate the binary."));
        return;
    }
    const bool isPQ = (m_keyAlgorithmMode == 0);
    const QString name = isPQ ? QStringLiteral("pq-key.txt") : QStringLiteral("classic-key.txt");
    m_picker->saveFile(
        QStringLiteral("rawKey"),
        isPQ ? tr("Save Post-Quantum Private Key (0600)") : tr("Save Classic X25519 Private Key (0600)"),
        QDir(defaultDocumentsOrHome()).filePath(name)
    );
}

void Backend::runQuickPQKeygen(const QString &outputPath) {
    clearStatus();
    setBusy(true);
    const QString keygenPath = m_binaries.ageKeygen;

    runInBackground<AgeResult>(
        this,
        [=]() { return AgeEngine::generateKeypair(keygenPath, outputPath, KeyAlgorithm::PostQuantumHybrid, true); },
        [this, outputPath](AgeResult res) {
            setBusy(false);
            if (!res.ok) {
                showBanner(QStringLiteral("error"), res.errorMessage);
                return;
            }
            m_lastGeneratedKeyFilePath = outputPath;
            m_generatedKeyIsPQ = res.value.startsWith("age1pq1");
            m_generatedKeyInfo = tr("Post-Quantum Hybrid (ML-KEM-768 + X25519) · 0600 · %1").arg(outputPath);
            m_generatedPubKey = res.value;
            m_canUseGeneratedInEncrypt = true;
            emit keychainChanged();

            m_encRecipientsFile = outputPath;
            m_encMethodMode = 0;
            m_decIdentityPath = outputPath;
            emit encryptStateChanged();
            emit decryptStateChanged();
            refreshPlannedEncryptCipher();
            showBanner(QStringLiteral("success"), tr("Created Post-Quantum keypair (0600) and selected it for encryption."));
        }
    );
}

void Backend::runGenerateRawKey(const QString &outputPath) {
    clearStatus();
    setBusy(true);
    const QString keygenPath = m_binaries.ageKeygen;
    const KeyAlgorithm algo = (m_keyAlgorithmMode == 0) ? KeyAlgorithm::PostQuantumHybrid : KeyAlgorithm::ClassicX25519;

    runInBackground<AgeResult>(
        this,
        [=]() { return AgeEngine::generateKeypair(keygenPath, outputPath, algo, true); },
        [this, outputPath](AgeResult res) {
            setBusy(false);
            if (!res.ok) {
                showBanner(QStringLiteral("error"), res.errorMessage);
                return;
            }
            const bool isPQ = res.value.startsWith("age1pq1");
            m_lastGeneratedKeyFilePath = outputPath;
            m_generatedKeyIsPQ = isPQ;
            m_generatedKeyInfo = isPQ
                                     ? tr("Post-Quantum Hybrid (ML-KEM-768 + X25519) · 0600 · %1").arg(outputPath)
                                     : tr("Legacy Classic X25519 · 0600 · %1").arg(outputPath);
            m_generatedPubKey = res.value;
            m_canUseGeneratedInEncrypt = true;
            emit keychainChanged();
            showBanner(QStringLiteral("success"),
                       isPQ ? tr("Generated Post-Quantum Hybrid keypair (0600).")
                            : tr("Generated Classic X25519 keypair (0600)."));
        }
    );
}

void Backend::useGeneratedKeyInEncrypt() {
    if (m_lastGeneratedKeyFilePath.isEmpty())
        return;
    m_encRecipientsFile = m_lastGeneratedKeyFilePath;
    m_decIdentityPath = m_lastGeneratedKeyFilePath;
    m_encMethodMode = 0;
    emit encryptStateChanged();
    emit decryptStateChanged();
    refreshPlannedEncryptCipher();
    setActivePage(0);
    showBanner(QStringLiteral("success"), tr("Selected %1 for encryption and decryption.").arg(m_lastGeneratedKeyFilePath));
}

void Backend::inspectKeyClicked() {
    if (m_busy)
        return;
    if (m_binaries.ageKeygen.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("Could not find age-keygen. Install age or locate the binary."));
        return;
    }
    m_picker->openFile(QStringLiteral("inspectKey"), tr("Choose Age Key File"), defaultDocumentsOrHome());
}

void Backend::runInspectKey(const QString &identityPath) {
    clearStatus();
    setBusy(true);
    const QString keygenPath = m_binaries.ageKeygen;

    runInBackground<AgeResult>(
        this,
        [=]() { return AgeEngine::publicKey(keygenPath, identityPath); },
        [this, identityPath](AgeResult res) {
            setBusy(false);
            if (!res.ok) {
                showBanner(QStringLiteral("error"), res.errorMessage);
                return;
            }
            const bool isPQ = res.value.startsWith("age1pq1");
            m_inspectedKeyIsPQ = isPQ;
            m_inspectedKeyInfo = isPQ
                                     ? tr("Post-Quantum Hybrid (ML-KEM-768 + X25519) · %1").arg(identityPath)
                                     : tr("Legacy Classic X25519 · %1").arg(identityPath);
            m_inspectedPubKey = res.value;
            emit keychainChanged();
        }
    );
}

void Backend::copyPublicKey(const QString &pubKey) {
    if (pubKey.trimmed().isEmpty())
        return;
    if (auto *cb = QGuiApplication::clipboard()) {
        cb->setText(pubKey.trimmed());
        showBanner(QStringLiteral("success"), tr("Public key copied to clipboard."));
    }
}

void Backend::savePublicKeyClicked(const QString &pubKey) {
    const QString trimmed = pubKey.trimmed();
    if (trimmed.isEmpty()) {
        showBanner(QStringLiteral("error"), tr("No public key available to save yet."));
        return;
    }
    m_pendingSavePublicKey = trimmed;
    const QString defaultName = trimmed.startsWith("age1pq1") ? QStringLiteral("pq-public.txt") : QStringLiteral("classic-public.txt");
    m_picker->saveFile(QStringLiteral("savePubKey"), tr("Save Cleartext Public Key"),
                       QDir(defaultDocumentsOrHome()).filePath(defaultName));
}

void Backend::locateAge() {
    m_picker->openFile(QStringLiteral("locateAge"), tr("Locate age Binary"), QStringLiteral("/usr/bin"));
}

void Backend::locateKeygen() {
    m_picker->openFile(QStringLiteral("locateKeygen"), tr("Locate age-keygen Binary"), QStringLiteral("/usr/bin"));
}

// MARK: - Recovery Guide & Global Wipe

QString Backend::recoveryGuideText() const {
    return QStringLiteral(
        "SALVAGE — OFFLINE RECOVERY & LONG-TERM DECRYPTOR GUIDE\n"
        "====================================================================\n\n"
        "SalvAge writes standard, unmodified age-encryption.org/v1 files with\n"
        "zero proprietary wrapping. You never need SalvAge to decrypt your files.\n\n"
        "--------------------------------------------------------------------\n"
        "1. DECRYPTING ON ANY PLATFORM (CLI)\n"
        "--------------------------------------------------------------------\n"
        "  • Passphrase file:\n"
        "      age -d -o output.txt secret.txt.age\n"
        "  • Key file (Post-Quantum ML-KEM-768+X25519 or Classic X25519):\n"
        "      age -d -i path/to/your-key.txt -o output.txt secret.txt.age\n"
        "  • Inspect header metadata:\n"
        "      age-inspect --json secret.txt.age\n\n"
        "--------------------------------------------------------------------\n"
        "2. UPSTREAM IMPLEMENTATIONS & SOURCE\n"
        "--------------------------------------------------------------------\n"
        "  • Reference Go implementation: https://github.com/FiloSottile/age\n"
        "  • Independent Rust implementation: https://github.com/str4d/rage\n"
        "  • Rebuild from Go source:\n"
        "      tar -xzf age-vX.Y.Z-source.tar.gz && cd age-*\n"
        "      go build -o age ./cmd/age\n\n"
        "--------------------------------------------------------------------\n"
        "3. REBUILDING A DECRYPTOR FROM SCRATCH (FAR FUTURE / NO BINARIES)\n"
        "--------------------------------------------------------------------\n"
        "Save the official age v1 specification alongside your backups:\n"
        "  • https://c2sp.org/age\n"
        "  • https://raw.githubusercontent.com/C2SP/C2SP/main/age.md\n\n"
        "Primitives used by age-encryption.org/v1:\n"
        "  • Payload:         STREAM ChaCha20-Poly1305 (64 KiB chunks) + HKDF-SHA-256\n"
        "  • Passphrase wrap: scrypt KDF -> ChaCha20-Poly1305\n"
        "  • Post-Quantum:    ML-KEM-768 (NIST FIPS 203) + X25519 hybrid KEM\n"
        "  • Classic key:     X25519 (RFC 7748)\n\n"
        "Tip: For 20+ year cold storage, a 24-word BIP-39 passphrase (scrypt)\n"
        "is quantum-safe and is the simplest stanza in age.md to re-implement.\n"
    );
}

void Backend::saveRecoveryGuide() {
    m_picker->saveFile(QStringLiteral("saveRecoveryGuide"), tr("Save Offline Recovery Guide"),
                       QDir(defaultDocumentsOrHome()).filePath(QStringLiteral("SalvAge-Recovery-Guide.txt")));
}

void Backend::copyRecoveryGuide() {
    if (auto *cb = QGuiApplication::clipboard()) {
        cb->setText(recoveryGuideText());
        showBanner(QStringLiteral("success"), tr("Copied offline recovery guide to clipboard."));
    }
}

void Backend::wipeAllSensitiveData(bool announce) {
    clearDecryptedPreview(false);
    clearEncryptText(false);
    hideMnemonic(true);
    m_decPassphrase.fill(QChar(0));
    m_decPassphrase.clear();
    emit decryptStateChanged();
    clearClipboardIfUnchanged();
    if (announce)
        showBanner(QStringLiteral("success"), tr("Wiped all RAM buffers, passphrases, and sensitive clipboard."));
}

// MARK: - Portal File Picker Routing

void Backend::onFileSelected(const QString &tag, const QString &localPath) {
    if (tag == "encInput") {
        applyEncryptInput(localPath);
    } else if (tag == "encOutput") {
        m_encOutputPath = localPath;
        m_encConfirmedOverwritePath = AgeEngine::standardizeAbsolutePath(localPath);
        emit encryptStateChanged();
    } else if (tag == "encRecipients") {
        setEncRecipientsFile(localPath);
    } else if (tag == "quickPQKey") {
        runQuickPQKeygen(localPath);
    } else if (tag == "decInput") {
        applyDecryptInput(localPath);
    } else if (tag == "decOutput") {
        m_decOutputPath = localPath;
        m_decConfirmedOverwritePath = AgeEngine::standardizeAbsolutePath(localPath);
        emit decryptStateChanged();
    } else if (tag == "decIdentity") {
        setDecIdentityPath(localPath);
        if (AgeEngine::isEncryptedIdentityFile(localPath))
            showBanner(QStringLiteral("success"), tr("Encrypted key file detected — SalvAge will unlock it in memory."));
    } else if (tag == "protectedKeyDir") {
        const QString prefix = (m_keyAlgorithmMode == 0) ? QStringLiteral("pq") : QStringLiteral("classic");
        const QString pubName = prefix + QStringLiteral("-public.txt");
        const QString encKeyName = prefix + QStringLiteral("-key-encrypted.age");
        m_pendingProtectedKeyDir = localPath;
        m_pendingProtectedKeyOverwrite = false;
        if (QFileInfo::exists(QDir(localPath).filePath(pubName))
            || QFileInfo::exists(QDir(localPath).filePath(encKeyName))) {
            emit askProtectedKeypairOverwrite(QFileInfo(localPath).fileName(), pubName, encKeyName);
        } else {
            emit askProtectedKeypairPassphrase(encKeyName);
        }
    } else if (tag == "rawKey") {
        runGenerateRawKey(localPath);
    } else if (tag == "inspectKey") {
        runInspectKey(localPath);
    } else if (tag == "savePubKey") {
        QSaveFile file(localPath);
        file.setDirectWriteFallback(false);
        if (!file.open(QIODevice::WriteOnly) || file.write((m_pendingSavePublicKey + QLatin1Char('\n')).toUtf8()) < 0
            || !file.commit()) {
            showBanner(QStringLiteral("error"), tr("Failed to save public key: %1").arg(file.errorString()));
        } else {
            showBanner(QStringLiteral("success"), tr("Saved cleartext public key to %1").arg(localPath));
        }
    } else if (tag == "saveRecoveryGuide") {
        QSaveFile file(localPath);
        file.setDirectWriteFallback(false);
        if (!file.open(QIODevice::WriteOnly) || file.write(recoveryGuideText().toUtf8()) < 0 || !file.commit()) {
            showBanner(QStringLiteral("error"), tr("Failed to save recovery guide: %1").arg(file.errorString()));
        } else {
            showBanner(QStringLiteral("success"), tr("Saved offline recovery guide to %1").arg(localPath));
        }
    } else if (tag == "locateAge") {
        if (!BinaryPaths::isExecutableRegularFile(localPath)) {
            showBanner(QStringLiteral("error"), tr("Selected file is not an executable regular file."));
            return;
        }
        m_binaries.age = localPath;
        refreshBinaryStatus(false);
    } else if (tag == "locateKeygen") {
        if (!BinaryPaths::isExecutableRegularFile(localPath)) {
            showBanner(QStringLiteral("error"), tr("Selected file is not an executable regular file."));
            return;
        }
        m_binaries.ageKeygen = localPath;
        emit binariesChanged();
    }
}

void Backend::onFilePickerFailed(const QString &message) {
    showBanner(QStringLiteral("error"), message);
}
