#include "age_engine.h"
#include "pty_helper.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMutex>
#include <QMutexLocker>
#include <QProcess>
#include <QSettings>
#include <QStandardPaths>
#include <QStringConverter>
#include <QUuid>

#include <arpa/inet.h>
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <functional>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <strings.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>

namespace {

constexpr auto kStagedPathsKey = "SalvAge/ActiveStagedPaths";
QMutex g_stagedPathsMutex;

void zeroBuffer(void *ptr, size_t len) {
    if (ptr && len > 0)
        explicit_bzero(ptr, len);
}

QString cleanError(const QString &raw) {
    return raw.trimmed();
}

QString cleanPtyOutput(const QString &raw) {
    QString normalized = raw;
    normalized.replace("\r\n", "\n");
    normalized.replace('\r', '\n');
    const QStringList lines = normalized.split('\n');
    QStringList kept;
    for (const QString &line : lines) {
        const QString trimmed = line.trimmed();
        if (trimmed.isEmpty())
            continue;
        if (trimmed.startsWith("Enter passphrase") || trimmed.startsWith("Confirm passphrase"))
            continue;
        kept.append(trimmed);
    }
    return kept.join('\n').trimmed();
}

void recordStagedPath(const QString &path) {
    QMutexLocker locker(&g_stagedPathsMutex);
    QSettings settings("salvage", "salvage");
    QStringList list = settings.value(kStagedPathsKey).toStringList();
    if (!list.contains(path)) {
        list.append(path);
        settings.setValue(kStagedPathsKey, list);
        settings.sync();
    }
}

void unrecordStagedPath(const QString &path) {
    QMutexLocker locker(&g_stagedPathsMutex);
    QSettings settings("salvage", "salvage");
    QStringList list = settings.value(kStagedPathsKey).toStringList();
    list.removeAll(path);
    if (list.isEmpty())
        settings.remove(kStagedPathsKey);
    else
        settings.setValue(kStagedPathsKey, list);
    settings.sync();
}

QString makeSiblingTempPath(const QString &destinationPath) {
    const QFileInfo info(destinationPath);
    const QString uuid = QUuid::createUuid().toString(QUuid::WithoutBraces);
    return info.dir().filePath(QStringLiteral(".%1.age-tmp-%2").arg(info.fileName(), uuid));
}

bool requireAbsolutePath(const QString &rawPath, const QString &label, QString *out, QString *error) {
    const QString trimmed = rawPath.trimmed();
    if (trimmed.isEmpty()) {
        *error = QStringLiteral("%1 cannot be empty.").arg(label);
        return false;
    }
    if (!trimmed.startsWith('/')) {
        *error = QStringLiteral("%1 must be an absolute path starting with '/'.").arg(label);
        return false;
    }
    *out = QDir::cleanPath(trimmed);
    return true;
}

bool validatePassphrase(const QString &passphrase, QString *error) {
    if (passphrase.isEmpty()) {
        *error = QStringLiteral("Passphrase cannot be empty.");
        return false;
    }
    QByteArray utf8 = passphrase.toUtf8();
    bool bad = false;
    for (unsigned char byte : utf8) {
        if (byte < 0x20 || byte == 0x7F) {
            bad = true;
            break;
        }
    }
    AgeEngine::zeroBytes(utf8);
    if (bad) {
        *error = QStringLiteral("Passphrase cannot contain control characters (ASCII < 0x20 or Delete/0x7F).");
        return false;
    }
    return true;
}

bool validateReadableInputPath(const QString &inputPath, QString *out, QString *error) {
    if (!requireAbsolutePath(inputPath, QStringLiteral("Input file path"), out, error))
        return false;
    const QFileInfo info(*out);
    if (!info.exists() || info.isDir() || !info.isReadable()) {
        *error = QStringLiteral("Input file does not exist or is not a readable regular file.");
        return false;
    }
    return true;
}

AgeResult validateOutputPath(const QString &outputPath, bool allowOverwrite, QString *out) {
    QString err;
    if (!requireAbsolutePath(outputPath, QStringLiteral("Output file path"), out, &err))
        return {false, false, {}, err, {}};
    const QFileInfo info(*out);
    if (info.exists()) {
        if (info.isDir())
            return {false, false, {}, QStringLiteral("Output path points to a directory, not a file: %1").arg(*out), {}};
        if (!allowOverwrite)
            return {false, true, *out, QStringLiteral("Output file already exists: %1").arg(*out), {}};
    }
    return {true, false, {}, {}, {}};
}

enum class KeyFileClass {
    IdentityPQ,
    IdentityClassic,
    IdentityEncrypted,
    RecipientsPQ,
    RecipientsMixed,
    RecipientsLarge
};

bool classifyKeyOrRecipientsFile(const QString &path, KeyFileClass *outClass, QString *error) {
    QString resolved;
    if (!requireAbsolutePath(path, QStringLiteral("Key / recipients file path"), &resolved, error))
        return false;
    const QFileInfo info(resolved);
    if (!info.exists() || !info.isReadable()) {
        *error = QStringLiteral("Key / recipients file is not readable: %1").arg(resolved);
        return false;
    }
    if (AgeEngine::isEncryptedIdentityFile(resolved)) {
        *outClass = KeyFileClass::IdentityEncrypted;
        return true;
    }

    constexpr qint64 kMaxInspectBytes = 1024 * 1024;
    if (info.size() > kMaxInspectBytes) {
        *outClass = KeyFileClass::RecipientsLarge;
        return true;
    }

    QFile file(resolved);
    if (!file.open(QIODevice::ReadOnly)) {
        *error = QStringLiteral("Could not open file: %1").arg(resolved);
        return false;
    }
    QByteArray sample = file.read(kMaxInspectBytes + 1);
    file.close();

    if (sample.size() > kMaxInspectBytes) {
        AgeEngine::zeroBytes(sample);
        *outClass = KeyFileClass::RecipientsLarge;
        return true;
    }

    const QString content = QString::fromUtf8(sample);
    AgeEngine::zeroBytes(sample);

    QStringList lines;
    for (const QString &raw : content.split('\n')) {
        const QString trimmed = raw.trimmed();
        if (!trimmed.isEmpty() && !trimmed.startsWith('#'))
            lines.append(trimmed);
    }

    if (lines.isEmpty()) {
        *error = QStringLiteral("Selected key / recipients file contains no keys.");
        return false;
    }

    bool hasSecret = false;
    for (const QString &l : lines) {
        if (l.startsWith("AGE-SECRET-KEY-") || l.startsWith("-----BEGIN")) {
            hasSecret = true;
            break;
        }
    }

    if (hasSecret) {
        bool allPQ = true;
        for (const QString &l : lines) {
            if (!l.startsWith("AGE-SECRET-KEY-PQ-1")) {
                allPQ = false;
                break;
            }
        }
        *outClass = allPQ ? KeyFileClass::IdentityPQ : KeyFileClass::IdentityClassic;
    } else {
        bool allPQ = true;
        for (const QString &l : lines) {
            if (!l.startsWith("age1pq1")) {
                allPQ = false;
                break;
            }
        }
        *outClass = allPQ ? KeyFileClass::RecipientsPQ : KeyFileClass::RecipientsMixed;
    }
    return true;
}

bool buildRecipientArgs(
    const QStringList &recipients,
    const QString &recipientsFile,
    bool armor,
    QStringList *argsOut,
    QString *error
) {
    QStringList cleaned;
    for (const QString &r : recipients) {
        const QString t = r.trimmed();
        if (!t.isEmpty() && !t.startsWith('#'))
            cleaned.append(t);
    }

    if (cleaned.isEmpty() && recipientsFile.trimmed().isEmpty()) {
        *error = QStringLiteral("Provide a post-quantum public key (age1pq1...) or select an identity / recipients file.");
        return false;
    }

    for (const QString &r : cleaned) {
        if (!r.startsWith("age1") && !r.startsWith("ssh-")) {
            *error = QStringLiteral("Invalid recipient format: '%1'. Expected an 'age1pq1...' or 'age1...' public key.").arg(r);
            return false;
        }
    }

    QStringList args = {"-e"};
    if (armor)
        args.append("-a");
    for (const QString &r : cleaned)
        args << "-r" << r;

    if (!recipientsFile.trimmed().isEmpty()) {
        QString resolvedRF;
        if (!requireAbsolutePath(recipientsFile, QStringLiteral("Key / recipients file path"), &resolvedRF, error))
            return false;
        KeyFileClass kind;
        if (!classifyKeyOrRecipientsFile(resolvedRF, &kind, error))
            return false;
        switch (kind) {
        case KeyFileClass::IdentityPQ:
        case KeyFileClass::IdentityClassic:
        case KeyFileClass::IdentityEncrypted:
            args << "-i" << resolvedRF;
            break;
        case KeyFileClass::RecipientsPQ:
        case KeyFileClass::RecipientsMixed:
        case KeyFileClass::RecipientsLarge:
            args << "-R" << resolvedRF;
            break;
        }
    }

    *argsOut = args;
    return true;
}

QString detectFileExtension(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    QByteArray sample = file.read(4096);
    file.close();
    if (sample.isEmpty())
        return QStringLiteral("txt");

    auto hasPrefix = [&](std::initializer_list<unsigned char> sig) {
        if (sample.size() < static_cast<qsizetype>(sig.size()))
            return false;
        qsizetype i = 0;
        for (unsigned char b : sig) {
            if (static_cast<unsigned char>(sample[i++]) != b)
                return false;
        }
        return true;
    };

    QString detected;
    if (hasPrefix({0x25, 0x50, 0x44, 0x46, 0x2D})) detected = QStringLiteral("pdf");
    else if (hasPrefix({0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A})) detected = QStringLiteral("png");
    else if (hasPrefix({0xFF, 0xD8, 0xFF})) detected = QStringLiteral("jpg");
    else if (hasPrefix({0x47, 0x49, 0x46, 0x38, 0x37, 0x61}) || hasPrefix({0x47, 0x49, 0x46, 0x38, 0x39, 0x61}))
        detected = QStringLiteral("gif");
    else if (sample.size() >= 12 && hasPrefix({0x52, 0x49, 0x46, 0x46}) && sample.mid(8, 4) == "WEBP")
        detected = QStringLiteral("webp");
    else if (hasPrefix({0x50, 0x4B, 0x03, 0x04})) {
        const QString latin = QString::fromLatin1(sample);
        if (latin.contains("word/")) detected = QStringLiteral("docx");
        else if (latin.contains("xl/")) detected = QStringLiteral("xlsx");
        else if (latin.contains("ppt/")) detected = QStringLiteral("pptx");
        else detected = QStringLiteral("zip");
    } else if (hasPrefix({0x1F, 0x8B})) detected = QStringLiteral("gz");
    else if (hasPrefix({0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C})) detected = QStringLiteral("7z");
    else if (hasPrefix({0x7B, 0x5C, 0x72, 0x74, 0x66})) detected = QStringLiteral("rtf");
    else if (sample.startsWith("SQLite format 3\0")) detected = QStringLiteral("sqlite");
    else if (hasPrefix({0x49, 0x44, 0x33}) || hasPrefix({0xFF, 0xFB})) detected = QStringLiteral("mp3");
    else if (sample.size() >= 12 && sample.mid(4, 4) == "ftyp") {
        const QByteArray brand = sample.mid(8, 4);
        if (brand == "heic" || brand == "heix" || brand == "mif1") detected = QStringLiteral("heic");
        else if (brand == "qt  ") detected = QStringLiteral("mov");
        else detected = QStringLiteral("mp4");
    } else if (!sample.contains('\0')) {
        QStringDecoder decoder(QStringDecoder::Utf8, QStringConverter::Flag::Stateless);
        const QString text = decoder.decode(sample);
        if (!decoder.hasError()) {
            const QString trimmed = text.trimmed();
            if (trimmed.startsWith("<!DOCTYPE html", Qt::CaseInsensitive) || trimmed.startsWith("<html", Qt::CaseInsensitive))
                detected = QStringLiteral("html");
            else if (trimmed.startsWith("<?xml"))
                detected = QStringLiteral("xml");
            else if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
                constexpr qint64 kMaxJsonBytes = 2 * 1024 * 1024;
                if (QFileInfo(path).size() <= kMaxJsonBytes) {
                    QFile full(path);
                    if (full.open(QIODevice::ReadOnly)) {
                        QByteArray fullData = full.readAll();
                        QJsonParseError pe;
                        QJsonDocument::fromJson(fullData, &pe);
                        AgeEngine::zeroBytes(fullData);
                        if (pe.error == QJsonParseError::NoError)
                            detected = QStringLiteral("json");
                    }
                }
                if (detected.isEmpty())
                    detected = QStringLiteral("txt");
            } else {
                detected = QStringLiteral("txt");
            }
        }
    }

    AgeEngine::zeroBytes(sample);
    return detected;
}

AgeResult publishStagedFile(
    const QString &tempPath,
    const QString &destinationPath,
    bool allowOverwrite,
    bool trashReplacedItem
) {
    const QByteArray src = QFile::encodeName(tempPath);
    const QByteArray dst = QFile::encodeName(destinationPath);

    if (!allowOverwrite) {
        // Atomic no-overwrite rename on Linux via renameat2(RENAME_NOREPLACE).
        const long rc = syscall(SYS_renameat2, AT_FDCWD, src.constData(), AT_FDCWD, dst.constData(), RENAME_NOREPLACE);
        if (rc == 0)
            return {true, false, {}, {}, destinationPath};
        if (errno == EEXIST)
            return {false, true, destinationPath, QStringLiteral("Output file already exists: %1").arg(destinationPath), {}};
        if (errno == EINVAL || errno == ENOSYS) {
            // Filesystem does not support RENAME_NOREPLACE; fall back to link + unlink.
            if (link(src.constData(), dst.constData()) == 0) {
                unlink(src.constData());
                return {true, false, {}, {}, destinationPath};
            }
            if (errno == EEXIST)
                return {false, true, destinationPath, QStringLiteral("Output file already exists: %1").arg(destinationPath), {}};
        }
        return {false, false, {}, QStringLiteral("Failed to publish output file: %1").arg(QString::fromLocal8Bit(strerror(errno))), {}};
    }

    if (trashReplacedItem && QFileInfo::exists(destinationPath))
        QFile::moveToTrash(destinationPath);

    if (rename(src.constData(), dst.constData()) != 0)
        return {false, false, {}, QStringLiteral("Failed to publish output file: %1").arg(QString::fromLocal8Bit(strerror(errno))), {}};
    return {true, false, {}, {}, destinationPath};
}

AgeResult withAtomicOutputFile(
    const QString &destinationPath,
    bool ownerOnly,
    bool allowOverwrite,
    bool inferExtensionIfMissing,
    const std::function<AgeResult(const QString &tempOut)> &operation
) {
    const QString tempPath = makeSiblingTempPath(destinationPath);
    const QByteArray tempBytes = QFile::encodeName(tempPath);
    const mode_t mode = ownerOnly ? (S_IRUSR | S_IWUSR) : (S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH);

    const int fd = open(tempBytes.constData(), O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, mode);
    if (fd < 0) {
        return {false, false, {},
                QStringLiteral("Could not create temporary output file in destination folder: %1")
                    .arg(QString::fromLocal8Bit(strerror(errno))),
                {}};
    }
    close(fd);
    recordStagedPath(tempPath);

    auto cleanup = [&]() {
        unlink(tempBytes.constData());
        unrecordStagedPath(tempPath);
    };

    AgeResult opRes = operation(tempPath);
    if (!opRes.ok) {
        cleanup();
        return opRes;
    }

    if (ownerOnly && chmod(tempBytes.constData(), S_IRUSR | S_IWUSR) != 0) {
        const QString err = QString::fromLocal8Bit(strerror(errno));
        cleanup();
        return {false, false, {}, QStringLiteral("Failed to enforce 0600 permissions on decrypted file: %1").arg(err), {}};
    }

    QString finalDestination = destinationPath;
    bool finalAllowOverwrite = allowOverwrite;
    if (inferExtensionIfMissing && QFileInfo(destinationPath).suffix().isEmpty()) {
        const QString ext = detectFileExtension(tempPath);
        if (!ext.isEmpty()) {
            finalDestination = destinationPath + QLatin1Char('.') + ext;
            finalAllowOverwrite = false;
        }
    }

    AgeResult pubRes = publishStagedFile(tempPath, finalDestination, finalAllowOverwrite, false);
    if (!pubRes.ok) {
        cleanup();
        return pubRes;
    }
    unrecordStagedPath(tempPath);
    return pubRes;
}

struct ProcessOutput {
    bool started = false;
    int exitCode = -1;
    QByteArray stdoutData;
    QByteArray stderrData;
    QString startError;
};

ProcessOutput runProcessSync(
    const QString &executable,
    const QStringList &arguments,
    const QByteArray *stdinData = nullptr,
    qsizetype maxStdoutBytes = 10 * 1024 * 1024,
    bool enforceStdoutLimit = false
) {
    ProcessOutput out;
    QProcess proc;
    proc.setProgram(executable);
    proc.setArguments(arguments);
    proc.start(stdinData ? QIODevice::ReadWrite : QIODevice::ReadOnly);
    if (!proc.waitForStarted(10000)) {
        out.startError = proc.errorString();
        return out;
    }
    out.started = true;

    QByteArray stdinCopy;
    qsizetype stdinOffset = 0;
    bool stdinOpen = false;
    if (stdinData) {
        stdinCopy = *stdinData;
        stdinOpen = true;
        if (stdinCopy.isEmpty()) {
            proc.closeWriteChannel();
            stdinOpen = false;
        } else {
            const qint64 written = proc.write(stdinCopy.constData(), stdinCopy.size());
            if (written > 0)
                stdinOffset += written;
            if (stdinOffset >= stdinCopy.size()) {
                proc.closeWriteChannel();
                stdinOpen = false;
            }
        }
    } else {
        proc.closeWriteChannel();
    }

    bool exceeded = false;
    while (proc.state() != QProcess::NotRunning) {
        if (stdinOpen && proc.bytesToWrite() == 0) {
            if (stdinOffset < stdinCopy.size()) {
                const qint64 written = proc.write(stdinCopy.constData() + stdinOffset, stdinCopy.size() - stdinOffset);
                if (written > 0)
                    stdinOffset += written;
                else {
                    proc.closeWriteChannel();
                    stdinOpen = false;
                }
            }
            if (stdinOffset >= stdinCopy.size()) {
                proc.closeWriteChannel();
                stdinOpen = false;
            }
        }

        proc.waitForReadyRead(50);
        const QByteArray chunk = proc.readAllStandardOutput();
        if (!chunk.isEmpty()) {
            if (enforceStdoutLimit && out.stdoutData.size() + chunk.size() > maxStdoutBytes) {
                exceeded = true;
                proc.terminate();
                if (!proc.waitForFinished(1000)) {
                    proc.kill();
                    proc.waitForFinished(1000);
                }
                break;
            }
            if (!enforceStdoutLimit) {
                const qsizetype remaining = maxStdoutBytes - out.stdoutData.size();
                if (remaining > 0)
                    out.stdoutData.append(chunk.left(remaining));
            } else {
                out.stdoutData.append(chunk);
            }
        }
        const QByteArray errChunk = proc.readAllStandardError();
        if (!errChunk.isEmpty() && out.stderrData.size() < 256 * 1024)
            out.stderrData.append(errChunk.left(256 * 1024 - out.stderrData.size()));
    }

    AgeEngine::zeroBytes(stdinCopy);

    if (!exceeded) {
        const QByteArray tailOut = proc.readAllStandardOutput();
        if (!tailOut.isEmpty()) {
            if (enforceStdoutLimit && out.stdoutData.size() + tailOut.size() > maxStdoutBytes) {
                exceeded = true;
            } else if (!enforceStdoutLimit) {
                const qsizetype remaining = maxStdoutBytes - out.stdoutData.size();
                if (remaining > 0)
                    out.stdoutData.append(tailOut.left(remaining));
            } else {
                out.stdoutData.append(tailOut);
            }
        }
        const QByteArray tailErr = proc.readAllStandardError();
        if (!tailErr.isEmpty() && out.stderrData.size() < 256 * 1024)
            out.stderrData.append(tailErr.left(256 * 1024 - out.stderrData.size()));
    }

    if (exceeded) {
        AgeEngine::zeroBytes(out.stdoutData);
        out.exitCode = -2;
        out.startError = QStringLiteral("Decrypted content exceeds the %1 MB in-memory limit. Use 'Decrypt to File' instead.")
                             .arg(maxStdoutBytes / (1024 * 1024));
        return out;
    }

    out.exitCode = (proc.exitStatus() == QProcess::NormalExit) ? proc.exitCode() : -1;
    return out;
}

void terminateAndReapChild(pid_t pid) {
    if (pid <= 0)
        return;
    kill(pid, SIGTERM);
    int status = 0;
    for (int i = 0; i < 25; ++i) {
        const pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == pid || (r < 0 && errno == ECHILD))
            return;
        usleep(10000);
    }
    kill(pid, SIGKILL);
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
}

bool writeSecretLine(const QString &secret, int fd, QString *error) {
    QByteArray bytes = secret.toUtf8();
    bytes.append('\n');

    qsizetype offset = 0;
    bool ok = true;
    while (offset < bytes.size()) {
        const ssize_t written = write(fd, bytes.constData() + offset, static_cast<size_t>(bytes.size() - offset));
        if (written < 0) {
            if (errno == EINTR)
                continue;
            *error = QStringLiteral("Failed to send passphrase to age.");
            ok = false;
            break;
        }
        offset += written;
    }
    AgeEngine::zeroBytes(bytes);
    return ok;
}

struct PtyRunResult {
    bool ok = false;
    QString errorMessage;
    QByteArray stdoutData;
};

PtyRunResult runPtyPassphrase(
    const QString &executable,
    const QStringList &arguments,
    const QString &passphrase,
    bool expectsConfirmPrompt,
    const QByteArray *stdinData = nullptr,
    bool captureStdout = false,
    qsizetype maxStdoutBytes = 10 * 1024 * 1024
) {
    PtyRunResult res;
    std::vector<QByteArray> argStorage;
    argStorage.reserve(static_cast<size_t>(arguments.size()) + 1);
    argStorage.push_back(QFile::encodeName(executable));
    for (const QString &arg : arguments)
        argStorage.push_back(arg.toUtf8());

    std::vector<char *> argv;
    argv.reserve(argStorage.size() + 1);
    for (QByteArray &item : argStorage)
        argv.push_back(item.data());
    argv.push_back(nullptr);

    int masterFD = -1;
    int stdinFD = -1;
    int stdoutFD = -1;
    pid_t pid = -1;

    const bool hasStdin = (stdinData != nullptr);
    const int spawnRc = age_spawn_pty(
        argStorage[0].constData(),
        argv.data(),
        &masterFD,
        hasStdin ? &stdinFD : nullptr,
        captureStdout ? &stdoutFD : nullptr,
        &pid
    );
    if (spawnRc != 0 || masterFD < 0 || pid <= 0) {
        res.errorMessage = QStringLiteral("Failed to launch age process: %1").arg(QString::fromLocal8Bit(strerror(errno)));
        return res;
    }

    bool masterOpen = true;
    bool stdinOpen = hasStdin && stdinFD >= 0;
    bool stdoutOpen = captureStdout && stdoutFD >= 0;
    bool childReaped = false;
    QByteArray stdinPayload = stdinData ? *stdinData : QByteArray();
    qsizetype stdinOffset = 0;

    if (stdinOpen) {
        const int flags = fcntl(stdinFD, F_GETFL, 0);
        if (flags >= 0)
            fcntl(stdinFD, F_SETFL, flags | O_NONBLOCK);
    }

    auto cleanup = [&]() {
        if (masterOpen) close(masterFD);
        if (stdinOpen) close(stdinFD);
        if (stdoutOpen) close(stdoutFD);
        AgeEngine::zeroBytes(stdinPayload);
        if (!childReaped && pid > 0)
            terminateAndReapChild(pid);
    };

    QString accumulated;
    bool sentInitial = false;
    bool sentConfirm = false;
    unsigned char buffer[4096];

    while (masterOpen || stdoutOpen || stdinOpen) {
        std::vector<pollfd> pfds;
        if (masterOpen) pfds.push_back({masterFD, POLLIN, 0});
        if (stdinOpen) pfds.push_back({stdinFD, POLLOUT, 0});
        if (stdoutOpen) pfds.push_back({stdoutFD, POLLIN, 0});

        const bool promptsAnswered = expectsConfirmPrompt ? (sentInitial && sentConfirm) : sentInitial;
        const int timeoutMs = (promptsAnswered && !stdinOpen) ? -1 : 30000;

        const int pollRc = poll(pfds.data(), static_cast<nfds_t>(pfds.size()), timeoutMs);
        if (pollRc < 0) {
            if (errno == EINTR)
                continue;
            break;
        }
        if (pollRc == 0) {
            AgeEngine::zeroBytes(res.stdoutData);
            terminateAndReapChild(pid);
            childReaped = true;
            cleanup();
            res.errorMessage = QStringLiteral("Timed out waiting for age passphrase prompt.");
            return res;
        }

        for (const pollfd &pfd : pfds) {
            if (pfd.fd == masterFD) {
                if (pfd.revents & POLLIN) {
                    const ssize_t n = read(masterFD, buffer, sizeof(buffer));
                    if (n > 0) {
                        accumulated += QString::fromUtf8(reinterpret_cast<const char *>(buffer), static_cast<qsizetype>(n));
                        QString writeErr;
                        if (!sentInitial && accumulated.contains("Enter passphrase")) {
                            if (!writeSecretLine(passphrase, masterFD, &writeErr)) {
                                AgeEngine::zeroBytes(res.stdoutData);
                                cleanup();
                                res.errorMessage = writeErr;
                                return res;
                            }
                            sentInitial = true;
                        } else if (sentInitial && !sentConfirm && accumulated.contains("Confirm passphrase")) {
                            if (!writeSecretLine(passphrase, masterFD, &writeErr)) {
                                AgeEngine::zeroBytes(res.stdoutData);
                                cleanup();
                                res.errorMessage = writeErr;
                                return res;
                            }
                            sentConfirm = true;
                        }
                    } else if (n == 0 || errno == EIO || errno != EINTR) {
                        close(masterFD);
                        masterOpen = false;
                    }
                } else if (pfd.revents & (POLLHUP | POLLERR | POLLNVAL)) {
                    close(masterFD);
                    masterOpen = false;
                }
            } else if (pfd.fd == stdinFD) {
                if (pfd.revents & POLLOUT) {
                    if (stdinOffset < stdinPayload.size()) {
                        const ssize_t w = write(stdinFD, stdinPayload.constData() + stdinOffset,
                                                static_cast<size_t>(stdinPayload.size() - stdinOffset));
                        if (w > 0) {
                            stdinOffset += w;
                        } else if (w < 0 && errno != EAGAIN && errno != EINTR) {
                            close(stdinFD);
                            stdinOpen = false;
                        }
                    }
                    if (stdinOffset >= stdinPayload.size()) {
                        close(stdinFD);
                        stdinOpen = false;
                    }
                } else if (pfd.revents & (POLLHUP | POLLERR | POLLNVAL)) {
                    close(stdinFD);
                    stdinOpen = false;
                }
            } else if (pfd.fd == stdoutFD) {
                if (pfd.revents & POLLIN) {
                    const ssize_t n = read(stdoutFD, buffer, sizeof(buffer));
                    if (n > 0) {
                        if (res.stdoutData.size() + n > maxStdoutBytes) {
                            zeroBuffer(buffer, sizeof(buffer));
                            AgeEngine::zeroBytes(res.stdoutData);
                            terminateAndReapChild(pid);
                            childReaped = true;
                            cleanup();
                            res.errorMessage = QStringLiteral("Decrypted content exceeds the %1 MB in-memory limit. Use 'Decrypt to File' instead.")
                                                   .arg(maxStdoutBytes / (1024 * 1024));
                            return res;
                        }
                        res.stdoutData.append(reinterpret_cast<const char *>(buffer), static_cast<qsizetype>(n));
                    } else if (n == 0 || errno != EINTR) {
                        close(stdoutFD);
                        stdoutOpen = false;
                    }
                } else if (pfd.revents & (POLLHUP | POLLERR | POLLNVAL)) {
                    close(stdoutFD);
                    stdoutOpen = false;
                }
            }
        }
    }

    zeroBuffer(buffer, sizeof(buffer));

    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    childReaped = true;
    cleanup();

    const bool exitedNormally = WIFEXITED(status);
    const int exitCode = exitedNormally ? WEXITSTATUS(status) : -1;
    if (!exitedNormally || exitCode != 0) {
        AgeEngine::zeroBytes(res.stdoutData);
        const QString cleaned = cleanPtyOutput(accumulated);
        res.errorMessage = cleaned.isEmpty() ? QStringLiteral("age exited with status %1.").arg(exitCode) : cleaned;
        return res;
    }

    res.ok = true;
    return res;
}

EncryptionCipherReport formatInspectionReport(
    const QStringList &stanzas,
    const QString &pqFlag,
    bool armored
) {
    QStringList uniqueStanzas;
    for (const QString &s : stanzas) {
        if (!uniqueStanzas.contains(s))
            uniqueStanzas.append(s);
    }

    QStringList descriptions;
    for (const QString &s : uniqueStanzas) {
        if (s == "mlkem768x25519")
            descriptions.append(QStringLiteral("ML-KEM-768 + X25519 Hybrid (mlkem768x25519)"));
        else if (s == "scrypt")
            descriptions.append(QStringLiteral("scrypt Passphrase KDF"));
        else if (s == "X25519")
            descriptions.append(QStringLiteral("Classic X25519 ECDH"));
        else
            descriptions.append(s);
    }

    QuantumSafety safety = QuantumSafety::Unknown;
    QString badge;
    if (pqFlag == "yes") {
        safety = QuantumSafety::PostQuantum;
        badge = (uniqueStanzas == QStringList{"scrypt"})
                    ? QStringLiteral("Quantum-Safe Symmetric")
                    : QStringLiteral("Post-Quantum Header");
    } else if (pqFlag == "no") {
        safety = QuantumSafety::LegacyNonPQ;
        badge = QStringLiteral("Legacy (Non-PQ)");
    } else {
        safety = QuantumSafety::Unknown;
        badge = QStringLiteral("Plugin / Custom Stanza");
    }

    return {
        badge,
        safety,
        descriptions.isEmpty() ? QStringLiteral("Unknown stanza") : descriptions.join(QStringLiteral(" + ")),
        QStringLiteral("STREAM · ChaCha20-Poly1305 + HKDF-SHA-256"),
        armored ? QStringLiteral("ASCII Armor (PEM)") : QStringLiteral("Binary (.age v1)"),
        uniqueStanzas,
        armored,
        static_cast<int>(stanzas.size())
    };
}

} // namespace

// MARK: - BinaryPaths

BinaryPaths BinaryPaths::discover() {
    return {
        findExecutable(QStringLiteral("age")),
        findExecutable(QStringLiteral("age-keygen")),
        findExecutable(QStringLiteral("age-inspect")),
    };
}

QString BinaryPaths::findExecutable(const QString &name) {
    const QStringList dirs = {
        QStringLiteral("/usr/bin"),
        QStringLiteral("/usr/local/bin"),
        QDir::homePath() + QStringLiteral("/.local/bin"),
    };
    for (const QString &dir : dirs) {
        const QString candidate = QDir(dir).filePath(name);
        if (isExecutableRegularFile(candidate))
            return candidate;
    }
    return {};
}

bool BinaryPaths::isExecutableRegularFile(const QString &path) {
    if (!path.startsWith('/'))
        return false;
    const QFileInfo info(path);
    return info.exists() && !info.isDir() && info.isExecutable();
}

// MARK: - AgeEngine

void AgeEngine::zeroBytes(QByteArray &data) {
    if (!data.isEmpty()) {
        explicit_bzero(data.data(), static_cast<size_t>(data.size()));
        data.clear();
    }
}

QString AgeEngine::standardizeAbsolutePath(const QString &rawPath) {
    const QString trimmed = rawPath.trimmed();
    if (!trimmed.startsWith('/'))
        return {};
    return QDir::cleanPath(trimmed);
}

void AgeEngine::cleanupStaleStagedFiles() {
    QStringList recorded;
    {
        QMutexLocker locker(&g_stagedPathsMutex);
        QSettings settings("salvage", "salvage");
        recorded = settings.value(kStagedPathsKey).toStringList();
        settings.remove(kStagedPathsKey);
        settings.sync();
    }
    for (const QString &path : recorded) {
        const QString base = QFileInfo(path).fileName();
        if (path.startsWith('/') && base.startsWith('.') && (base.contains(".age-tmp-") || base.startsWith(".salvage-rawkey-"))) {
            const QByteArray bytes = QFile::encodeName(path);
            unlink(bytes.constData());
        }
    }
}

AgeResult AgeEngine::version(const QString &agePath) {
    QString exec, err;
    if (!requireAbsolutePath(agePath, QStringLiteral("age binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    const ProcessOutput out = runProcessSync(exec, {"--version"});
    if (!out.started)
        return {false, false, {}, out.startError, {}};
    if (out.exitCode != 0)
        return {false, false, {}, cleanError(QString::fromUtf8(out.stderrData.isEmpty() ? out.stdoutData : out.stderrData)), {}};
    return {true, false, {}, {}, QString::fromUtf8(out.stdoutData).trimmed()};
}

AgeResult AgeEngine::encryptWithPassphrase(
    const QString &agePath,
    const QString &inputPath,
    const QString &outputPath,
    const QString &passphrase,
    bool armor,
    bool allowOverwrite
) {
    QString exec, resolvedInput, resolvedOutput, err;
    if (!requireAbsolutePath(agePath, QStringLiteral("age binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    if (!validateReadableInputPath(inputPath, &resolvedInput, &err))
        return {false, false, {}, err, {}};
    const AgeResult outCheck = validateOutputPath(outputPath, allowOverwrite, &resolvedOutput);
    if (!outCheck.ok)
        return outCheck;
    if (resolvedInput == resolvedOutput)
        return {false, false, {}, QStringLiteral("Output path cannot be the same as the input path."), {}};
    if (!validatePassphrase(passphrase, &err))
        return {false, false, {}, err, {}};

    return withAtomicOutputFile(resolvedOutput, false, allowOverwrite, false, [&](const QString &tempOut) -> AgeResult {
        QStringList args = {"-e", "-p"};
        if (armor)
            args.append("-a");
        args << "-o" << tempOut << "--" << resolvedInput;
        const PtyRunResult pty = runPtyPassphrase(exec, args, passphrase, true);
        if (!pty.ok)
            return {false, false, {}, pty.errorMessage, {}};
        return {true, false, {}, {}, {}};
    });
}

AgeResult AgeEngine::encryptWithRecipients(
    const QString &agePath,
    const QString &inputPath,
    const QString &outputPath,
    const QStringList &recipients,
    const QString &recipientsFile,
    const QString &identityPassphrase,
    bool armor,
    bool allowOverwrite
) {
    QString exec, resolvedInput, resolvedOutput, err;
    if (!requireAbsolutePath(agePath, QStringLiteral("age binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    if (!validateReadableInputPath(inputPath, &resolvedInput, &err))
        return {false, false, {}, err, {}};
    const AgeResult outCheck = validateOutputPath(outputPath, allowOverwrite, &resolvedOutput);
    if (!outCheck.ok)
        return outCheck;
    if (resolvedInput == resolvedOutput)
        return {false, false, {}, QStringLiteral("Output path cannot be the same as the input path."), {}};
    if (!identityPassphrase.isEmpty() && !validatePassphrase(identityPassphrase, &err))
        return {false, false, {}, err, {}};

    QStringList baseArgs;
    if (!buildRecipientArgs(recipients, recipientsFile, armor, &baseArgs, &err))
        return {false, false, {}, err, {}};

    return withAtomicOutputFile(resolvedOutput, false, allowOverwrite, false, [&](const QString &tempOut) -> AgeResult {
        QStringList args = baseArgs;
        args << "-o" << tempOut << "--" << resolvedInput;
        if (!identityPassphrase.isEmpty()) {
            const PtyRunResult pty = runPtyPassphrase(exec, args, identityPassphrase, false);
            if (!pty.ok)
                return {false, false, {}, pty.errorMessage, {}};
            return {true, false, {}, {}, {}};
        }
        const ProcessOutput out = runProcessSync(exec, args);
        if (!out.started)
            return {false, false, {}, out.startError, {}};
        if (out.exitCode != 0)
            return {false, false, {}, cleanError(QString::fromUtf8(out.stderrData.isEmpty() ? out.stdoutData : out.stderrData)), {}};
        return {true, false, {}, {}, {}};
    });
}

AgeResult AgeEngine::encryptTextWithPassphrase(
    const QString &agePath,
    const QString &plaintext,
    const QString &outputPath,
    const QString &passphrase,
    bool armor,
    bool allowOverwrite
) {
    QString exec, resolvedOutput, err;
    if (!requireAbsolutePath(agePath, QStringLiteral("age binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    const AgeResult outCheck = validateOutputPath(outputPath, allowOverwrite, &resolvedOutput);
    if (!outCheck.ok)
        return outCheck;
    if (plaintext.isEmpty())
        return {false, false, {}, QStringLiteral("Text to encrypt cannot be empty."), {}};
    if (!validatePassphrase(passphrase, &err))
        return {false, false, {}, err, {}};

    QByteArray stdinData = plaintext.toUtf8();
    AgeResult res = withAtomicOutputFile(resolvedOutput, false, allowOverwrite, false, [&](const QString &tempOut) -> AgeResult {
        QStringList args = {"-e", "-p"};
        if (armor)
            args.append("-a");
        args << "-o" << tempOut;
        const PtyRunResult pty = runPtyPassphrase(exec, args, passphrase, true, &stdinData);
        if (!pty.ok)
            return {false, false, {}, pty.errorMessage, {}};
        return {true, false, {}, {}, {}};
    });
    zeroBytes(stdinData);
    return res;
}

AgeResult AgeEngine::encryptTextWithRecipients(
    const QString &agePath,
    const QString &plaintext,
    const QString &outputPath,
    const QStringList &recipients,
    const QString &recipientsFile,
    const QString &identityPassphrase,
    bool armor,
    bool allowOverwrite
) {
    QString exec, resolvedOutput, err;
    if (!requireAbsolutePath(agePath, QStringLiteral("age binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    const AgeResult outCheck = validateOutputPath(outputPath, allowOverwrite, &resolvedOutput);
    if (!outCheck.ok)
        return outCheck;
    if (plaintext.isEmpty())
        return {false, false, {}, QStringLiteral("Text to encrypt cannot be empty."), {}};
    if (!identityPassphrase.isEmpty() && !validatePassphrase(identityPassphrase, &err))
        return {false, false, {}, err, {}};

    QStringList baseArgs;
    if (!buildRecipientArgs(recipients, recipientsFile, armor, &baseArgs, &err))
        return {false, false, {}, err, {}};

    QByteArray stdinData = plaintext.toUtf8();
    AgeResult res = withAtomicOutputFile(resolvedOutput, false, allowOverwrite, false, [&](const QString &tempOut) -> AgeResult {
        QStringList args = baseArgs;
        args << "-o" << tempOut;
        if (!identityPassphrase.isEmpty()) {
            const PtyRunResult pty = runPtyPassphrase(exec, args, identityPassphrase, false, &stdinData);
            if (!pty.ok)
                return {false, false, {}, pty.errorMessage, {}};
            return {true, false, {}, {}, {}};
        }
        const ProcessOutput out = runProcessSync(exec, args, &stdinData);
        if (!out.started)
            return {false, false, {}, out.startError, {}};
        if (out.exitCode != 0)
            return {false, false, {}, cleanError(QString::fromUtf8(out.stderrData.isEmpty() ? out.stdoutData : out.stderrData)), {}};
        return {true, false, {}, {}, {}};
    });
    zeroBytes(stdinData);
    return res;
}

AgeResult AgeEngine::decryptWithPassphrase(
    const QString &agePath,
    const QString &inputPath,
    const QString &outputPath,
    const QString &passphrase,
    bool allowOverwrite
) {
    QString exec, resolvedInput, resolvedOutput, err;
    if (!requireAbsolutePath(agePath, QStringLiteral("age binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    if (!validateReadableInputPath(inputPath, &resolvedInput, &err))
        return {false, false, {}, err, {}};
    const AgeResult outCheck = validateOutputPath(outputPath, allowOverwrite, &resolvedOutput);
    if (!outCheck.ok)
        return outCheck;
    if (resolvedInput == resolvedOutput)
        return {false, false, {}, QStringLiteral("Output path cannot be the same as the input path."), {}};
    if (!validatePassphrase(passphrase, &err))
        return {false, false, {}, err, {}};

    return withAtomicOutputFile(resolvedOutput, true, allowOverwrite, true, [&](const QString &tempOut) -> AgeResult {
        const QStringList args = {"-d", "-o", tempOut, "--", resolvedInput};
        const PtyRunResult pty = runPtyPassphrase(exec, args, passphrase, false);
        if (!pty.ok)
            return {false, false, {}, pty.errorMessage, {}};
        return {true, false, {}, {}, {}};
    });
}

AgeResult AgeEngine::decryptWithIdentity(
    const QString &agePath,
    const QString &inputPath,
    const QString &outputPath,
    const QString &identityPath,
    const QString &identityPassphrase,
    bool allowOverwrite
) {
    QString exec, resolvedInput, resolvedOutput, resolvedIdentity, err;
    if (!requireAbsolutePath(agePath, QStringLiteral("age binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    if (!validateReadableInputPath(inputPath, &resolvedInput, &err))
        return {false, false, {}, err, {}};
    const AgeResult outCheck = validateOutputPath(outputPath, allowOverwrite, &resolvedOutput);
    if (!outCheck.ok)
        return outCheck;
    if (resolvedInput == resolvedOutput)
        return {false, false, {}, QStringLiteral("Output path cannot be the same as the input path."), {}};
    if (!requireAbsolutePath(identityPath, QStringLiteral("Identity key file path"), &resolvedIdentity, &err))
        return {false, false, {}, err, {}};
    if (!QFileInfo(resolvedIdentity).isReadable())
        return {false, false, {}, QStringLiteral("Identity (key) file is not readable: %1").arg(resolvedIdentity), {}};
    if (!identityPassphrase.isEmpty() && !validatePassphrase(identityPassphrase, &err))
        return {false, false, {}, err, {}};

    return withAtomicOutputFile(resolvedOutput, true, allowOverwrite, true, [&](const QString &tempOut) -> AgeResult {
        const QStringList args = {"-d", "-i", resolvedIdentity, "-o", tempOut, "--", resolvedInput};
        if (!identityPassphrase.isEmpty()) {
            const PtyRunResult pty = runPtyPassphrase(exec, args, identityPassphrase, false);
            if (!pty.ok)
                return {false, false, {}, pty.errorMessage, {}};
            return {true, false, {}, {}, {}};
        }
        const ProcessOutput out = runProcessSync(exec, args);
        if (!out.started)
            return {false, false, {}, out.startError, {}};
        if (out.exitCode != 0)
            return {false, false, {}, cleanError(QString::fromUtf8(out.stderrData.isEmpty() ? out.stdoutData : out.stderrData)), {}};
        return {true, false, {}, {}, {}};
    });
}

AgeResult AgeEngine::decryptToMemoryWithPassphrase(
    const QString &agePath,
    const QString &inputPath,
    const QString &passphrase,
    qsizetype maxBytes
) {
    QString exec, resolvedInput, err;
    if (!requireAbsolutePath(agePath, QStringLiteral("age binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    if (!validateReadableInputPath(inputPath, &resolvedInput, &err))
        return {false, false, {}, err, {}};
    if (!validatePassphrase(passphrase, &err))
        return {false, false, {}, err, {}};

    const QStringList args = {"-d", "--", resolvedInput};
    PtyRunResult pty = runPtyPassphrase(exec, args, passphrase, false, nullptr, true, maxBytes);
    if (!pty.ok)
        return {false, false, {}, pty.errorMessage, {}};

    QStringDecoder decoder(QStringDecoder::Utf8, QStringConverter::Flag::Stateless);
    const QString text = decoder.decode(pty.stdoutData);
    const bool hasError = decoder.hasError();
    zeroBytes(pty.stdoutData);
    if (hasError)
        return {false, false, {}, QStringLiteral("Decrypted content is not valid UTF-8 text. Use 'Decrypt to File' for binary files."), {}};
    return {true, false, {}, {}, text};
}

AgeResult AgeEngine::decryptToMemoryWithIdentity(
    const QString &agePath,
    const QString &inputPath,
    const QString &identityPath,
    const QString &identityPassphrase,
    qsizetype maxBytes
) {
    QString exec, resolvedInput, resolvedIdentity, err;
    if (!requireAbsolutePath(agePath, QStringLiteral("age binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    if (!validateReadableInputPath(inputPath, &resolvedInput, &err))
        return {false, false, {}, err, {}};
    if (!requireAbsolutePath(identityPath, QStringLiteral("Identity key file path"), &resolvedIdentity, &err))
        return {false, false, {}, err, {}};
    if (!QFileInfo(resolvedIdentity).isReadable())
        return {false, false, {}, QStringLiteral("Identity (key) file is not readable: %1").arg(resolvedIdentity), {}};
    if (!identityPassphrase.isEmpty() && !validatePassphrase(identityPassphrase, &err))
        return {false, false, {}, err, {}};

    const QStringList args = {"-d", "-i", resolvedIdentity, "--", resolvedInput};
    QByteArray rawData;
    if (!identityPassphrase.isEmpty()) {
        PtyRunResult pty = runPtyPassphrase(exec, args, identityPassphrase, false, nullptr, true, maxBytes);
        if (!pty.ok)
            return {false, false, {}, pty.errorMessage, {}};
        rawData = std::move(pty.stdoutData);
    } else {
        ProcessOutput out = runProcessSync(exec, args, nullptr, maxBytes, true);
        if (!out.started)
            return {false, false, {}, out.startError, {}};
        if (out.exitCode == -2)
            return {false, false, {}, out.startError, {}};
        if (out.exitCode != 0) {
            zeroBytes(out.stdoutData);
            return {false, false, {}, cleanError(QString::fromUtf8(out.stderrData)), {}};
        }
        rawData = std::move(out.stdoutData);
    }

    QStringDecoder decoder(QStringDecoder::Utf8, QStringConverter::Flag::Stateless);
    const QString text = decoder.decode(rawData);
    const bool hasError = decoder.hasError();
    zeroBytes(rawData);
    if (hasError)
        return {false, false, {}, QStringLiteral("Decrypted content is not valid UTF-8 text. Use 'Decrypt to File' for binary files."), {}};
    return {true, false, {}, {}, text};
}

AgeResult AgeEngine::generateKeypair(
    const QString &keygenPath,
    const QString &outputPath,
    KeyAlgorithm algorithm,
    bool allowOverwrite
) {
    QString exec, resolvedOutput, err;
    if (!requireAbsolutePath(keygenPath, QStringLiteral("age-keygen binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    const AgeResult outCheck = validateOutputPath(outputPath, allowOverwrite, &resolvedOutput);
    if (!outCheck.ok)
        return outCheck;

    const QString tempPath = makeSiblingTempPath(resolvedOutput);
    const QByteArray tempBytes = QFile::encodeName(tempPath);
    recordStagedPath(tempPath);

    auto cleanup = [&]() {
        unlink(tempBytes.constData());
        unrecordStagedPath(tempPath);
    };

    ProcessOutput procOut;
    if (algorithm == KeyAlgorithm::PostQuantumHybrid) {
        procOut = runProcessSync(exec, {"-pq", "-o", tempPath});
    } else {
        procOut = runProcessSync(exec, {"-pq=false", "-o", tempPath});
        if (procOut.exitCode != 0 && !QFileInfo::exists(tempPath))
            procOut = runProcessSync(exec, {"-o", tempPath});
    }

    if (!procOut.started) {
        cleanup();
        return {false, false, {}, procOut.startError, {}};
    }
    if (procOut.exitCode != 0) {
        cleanup();
        return {false, false, {}, cleanError(QString::fromUtf8(procOut.stderrData.isEmpty() ? procOut.stdoutData : procOut.stderrData)), {}};
    }

    if (chmod(tempBytes.constData(), S_IRUSR | S_IWUSR) != 0) {
        const QString chmodErr = QString::fromLocal8Bit(strerror(errno));
        cleanup();
        return {false, false, {}, QStringLiteral("Failed to set 0600 permissions on generated key: %1").arg(chmodErr), {}};
    }

    const AgeResult pubRes = publicKey(exec, tempPath);
    if (!pubRes.ok) {
        cleanup();
        return pubRes;
    }

    const AgeResult pubFile = publishStagedFile(tempPath, resolvedOutput, allowOverwrite, true);
    if (!pubFile.ok) {
        cleanup();
        return pubFile;
    }
    unrecordStagedPath(tempPath);
    return {true, false, {}, {}, pubRes.value};
}

ProtectedKeypairOpResult AgeEngine::generateProtectedKeypair(
    const QString &agePath,
    const QString &keygenPath,
    const QString &directoryPath,
    const QString &passphrase,
    KeyAlgorithm algorithm,
    bool allowOverwrite
) {
    QString ageExec, keygenExec, resolvedDir, err;
    if (!requireAbsolutePath(agePath, QStringLiteral("age binary path"), &ageExec, &err))
        return {false, err, {}};
    if (!requireAbsolutePath(keygenPath, QStringLiteral("age-keygen binary path"), &keygenExec, &err))
        return {false, err, {}};
    if (!requireAbsolutePath(directoryPath, QStringLiteral("Destination folder"), &resolvedDir, &err))
        return {false, err, {}};
    if (!validatePassphrase(passphrase, &err))
        return {false, err, {}};

    const QFileInfo dirInfo(resolvedDir);
    if (!dirInfo.exists() || !dirInfo.isDir())
        return {false, QStringLiteral("Destination is not a valid folder: %1").arg(resolvedDir), {}};

    const QString prefix = (algorithm == KeyAlgorithm::PostQuantumHybrid) ? QStringLiteral("pq") : QStringLiteral("classic");
    const QString publicKeyPath = QDir(resolvedDir).filePath(prefix + QStringLiteral("-public.txt"));
    const QString encryptedKeyPath = QDir(resolvedDir).filePath(prefix + QStringLiteral("-key-encrypted.age"));

    QString dummy;
    const AgeResult checkPub = validateOutputPath(publicKeyPath, allowOverwrite, &dummy);
    if (!checkPub.ok)
        return {false, checkPub.errorMessage, {}};
    const AgeResult checkEnc = validateOutputPath(encryptedKeyPath, allowOverwrite, &dummy);
    if (!checkEnc.ok)
        return {false, checkEnc.errorMessage, {}};

    const QString tempDir = QStandardPaths::writableLocation(QStandardPaths::TempLocation);
    const QString uuid = QUuid::createUuid().toString(QUuid::WithoutBraces);
    const QString tempRawKey = QDir(tempDir.isEmpty() ? QStringLiteral("/tmp") : tempDir)
                                   .filePath(QStringLiteral(".salvage-rawkey-%1.tmp").arg(uuid));
    const QByteArray tempRawBytes = QFile::encodeName(tempRawKey);
    recordStagedPath(tempRawKey);

    auto scrubAndUnlinkRawKey = [&]() {
        const int fd = open(tempRawBytes.constData(), O_RDWR | O_CLOEXEC);
        if (fd >= 0) {
            struct stat st;
            if (fstat(fd, &st) == 0 && st.st_size > 0) {
                const size_t toZero = static_cast<size_t>(std::min<off_t>(st.st_size, 65536));
                std::vector<char> zeros(toZero, 0);
                lseek(fd, 0, SEEK_SET);
                ssize_t ignored = write(fd, zeros.data(), toZero);
                Q_UNUSED(ignored);
                fsync(fd);
            }
            close(fd);
        }
        unlink(tempRawBytes.constData());
        unrecordStagedPath(tempRawKey);
    };

    ProcessOutput keygenOut;
    if (algorithm == KeyAlgorithm::PostQuantumHybrid) {
        keygenOut = runProcessSync(keygenExec, {"-pq", "-o", tempRawKey});
    } else {
        keygenOut = runProcessSync(keygenExec, {"-pq=false", "-o", tempRawKey});
        if (keygenOut.exitCode != 0 && !QFileInfo::exists(tempRawKey))
            keygenOut = runProcessSync(keygenExec, {"-o", tempRawKey});
    }

    if (!keygenOut.started || keygenOut.exitCode != 0) {
        scrubAndUnlinkRawKey();
        const QString msg = !keygenOut.started
                                ? keygenOut.startError
                                : cleanError(QString::fromUtf8(keygenOut.stderrData.isEmpty() ? keygenOut.stdoutData : keygenOut.stderrData));
        return {false, msg, {}};
    }

    if (chmod(tempRawBytes.constData(), S_IRUSR | S_IWUSR) != 0) {
        const QString chmodErr = QString::fromLocal8Bit(strerror(errno));
        scrubAndUnlinkRawKey();
        return {false, QStringLiteral("Failed to set 0600 permissions on temporary key: %1").arg(chmodErr), {}};
    }

    const AgeResult pubRes = publicKey(keygenExec, tempRawKey);
    if (!pubRes.ok) {
        scrubAndUnlinkRawKey();
        return {false, pubRes.errorMessage, {}};
    }

    const AgeResult encRes = encryptWithPassphrase(ageExec, tempRawKey, encryptedKeyPath, passphrase, false, allowOverwrite);
    scrubAndUnlinkRawKey();
    if (!encRes.ok)
        return {false, encRes.errorMessage, {}};

    const AgeResult pubWrite = withAtomicOutputFile(publicKeyPath, false, allowOverwrite, false, [&](const QString &tempPub) -> AgeResult {
        QFile file(tempPub);
        if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate))
            return {false, false, {}, QStringLiteral("Failed to write public key file."), {}};
        const QByteArray payload = (pubRes.value + QLatin1Char('\n')).toUtf8();
        if (file.write(payload) != payload.size())
            return {false, false, {}, QStringLiteral("Failed to write complete public key file."), {}};
        file.flush();
        return {true, false, {}, {}, {}};
    });
    if (!pubWrite.ok)
        return {false, pubWrite.errorMessage, {}};

    return {true, {}, {pubRes.value, publicKeyPath, encryptedKeyPath}};
}

AgeResult AgeEngine::publicKey(const QString &keygenPath, const QString &identityPath) {
    QString exec, resolvedIdentity, err;
    if (!requireAbsolutePath(keygenPath, QStringLiteral("age-keygen binary path"), &exec, &err))
        return {false, false, {}, err, {}};
    if (!requireAbsolutePath(identityPath, QStringLiteral("Key file path"), &resolvedIdentity, &err))
        return {false, false, {}, err, {}};
    if (!QFileInfo(resolvedIdentity).isReadable())
        return {false, false, {}, QStringLiteral("Key file is not readable: %1").arg(resolvedIdentity), {}};

    const ProcessOutput out = runProcessSync(exec, {"-y", "--", resolvedIdentity});
    if (!out.started)
        return {false, false, {}, out.startError, {}};
    if (out.exitCode != 0)
        return {false, false, {}, cleanError(QString::fromUtf8(out.stderrData.isEmpty() ? out.stdoutData : out.stderrData)), {}};
    return {true, false, {}, {}, QString::fromUtf8(out.stdoutData).trimmed()};
}

bool AgeEngine::isEncryptedIdentityFile(const QString &path) {
    const QString resolved = standardizeAbsolutePath(path);
    if (resolved.isEmpty() || !QFileInfo(resolved).isReadable())
        return false;
    QFile file(resolved);
    if (!file.open(QIODevice::ReadOnly))
        return false;
    QByteArray header = file.read(128);
    file.close();
    if (header.isEmpty())
        return false;
    const QString trimmed = QString::fromUtf8(header).trimmed();
    zeroBytes(header);
    return trimmed.startsWith("age-encryption.org/v1")
           || trimmed.startsWith("-----BEGIN AGE ENCRYPTED FILE-----");
}

EncryptionCipherReport AgeEngine::describePlannedEncryption(
    bool isPassphrase,
    const QStringList &recipients,
    const QString &recipientsFile,
    bool armor
) {
    const QString encoding = armor ? QStringLiteral("ASCII Armor (PEM · -a)") : QStringLiteral("Binary (.age v1)");
    const QString payload = QStringLiteral("STREAM · ChaCha20-Poly1305 (64 KiB chunks) + HKDF-SHA-256");

    if (isPassphrase) {
        return {
            QStringLiteral("Quantum-Safe Symmetric"),
            QuantumSafety::PostQuantum,
            QStringLiteral("scrypt Passphrase KDF → ChaCha20-Poly1305 file-key wrap"),
            payload,
            encoding,
            {QStringLiteral("scrypt")},
            armor,
            1
        };
    }

    QStringList cleaned;
    for (const QString &r : recipients) {
        const QString t = r.trimmed();
        if (!t.isEmpty() && !t.startsWith('#'))
            cleaned.append(t);
    }

    bool hasPQ = false;
    bool hasLegacy = false;
    bool hasUnknownFile = false;
    for (const QString &r : cleaned) {
        if (r.startsWith("age1pq1"))
            hasPQ = true;
        else
            hasLegacy = true;
    }

    if (!recipientsFile.trimmed().isEmpty()) {
        KeyFileClass kind;
        QString err;
        if (classifyKeyOrRecipientsFile(recipientsFile, &kind, &err)) {
            switch (kind) {
            case KeyFileClass::IdentityPQ:
            case KeyFileClass::RecipientsPQ:
                hasPQ = true;
                break;
            case KeyFileClass::IdentityClassic:
            case KeyFileClass::RecipientsMixed:
                hasLegacy = true;
                break;
            case KeyFileClass::RecipientsLarge:
            case KeyFileClass::IdentityEncrypted:
                hasUnknownFile = true;
                break;
            }
        } else {
            hasUnknownFile = true;
        }
    }

    if (hasUnknownFile) {
        return {
            QStringLiteral("Encrypted / Unclassified Key File"),
            QuantumSafety::Unknown,
            QStringLiteral("Key file is encrypted or >1 MB — exact stanza verified with age-inspect after encrypt"),
            payload,
            encoding,
            {},
            armor,
            1
        };
    }
    if (!hasPQ && !hasLegacy) {
        return {
            QStringLiteral("Awaiting Key (PQ Default)"),
            QuantumSafety::Unknown,
            QStringLiteral("Select a Post-Quantum identity (age1pq1...) or generate one above"),
            payload,
            encoding,
            {},
            armor,
            1
        };
    }
    if (hasPQ && !hasLegacy) {
        return {
            QStringLiteral("Post-Quantum Hybrid"),
            QuantumSafety::PostQuantum,
            QStringLiteral("ML-KEM-768 + X25519 Hybrid KEM (mlkem768x25519) + HKDF-SHA-256"),
            payload,
            encoding,
            {QStringLiteral("mlkem768x25519")},
            armor,
            1
        };
    }
    if (hasPQ && hasLegacy) {
        return {
            QStringLiteral("Mixed (Legacy Key Present)"),
            QuantumSafety::LegacyNonPQ,
            QStringLiteral("Mixed mlkem768x25519 + Classic X25519 (weakest recipient is non-PQ)"),
            payload,
            encoding,
            {QStringLiteral("mlkem768x25519"), QStringLiteral("X25519")},
            armor,
            2
        };
    }
    return {
        QStringLiteral("Legacy Classic X25519"),
        QuantumSafety::LegacyNonPQ,
        QStringLiteral("Classic X25519 ECDH (non-post-quantum) + HKDF-SHA-256"),
        payload,
        encoding,
        {QStringLiteral("X25519")},
        armor,
        1
    };
}

std::optional<EncryptionCipherReport> AgeEngine::inspectEncryptedFile(
    const QString &path,
    const QString &inspectBinary
) {
    QString resolved, err;
    if (!requireAbsolutePath(path, QStringLiteral("Encrypted file path"), &resolved, &err))
        return std::nullopt;
    if (!QFileInfo(resolved).isReadable() || !BinaryPaths::isExecutableRegularFile(inspectBinary))
        return std::nullopt;

    const ProcessOutput out = runProcessSync(inspectBinary, {"--json", "--", resolved});
    if (!out.started || out.exitCode != 0)
        return std::nullopt;

    const QJsonDocument doc = QJsonDocument::fromJson(out.stdoutData);
    if (!doc.isObject())
        return std::nullopt;
    const QJsonObject obj = doc.object();

    QStringList stanzas;
    for (const QJsonValue &val : obj.value("stanza_types").toArray()) {
        if (val.isString())
            stanzas.append(val.toString());
    }
    const QString pqFlag = obj.value("postquantum").toString(QStringLiteral("unknown"));
    const bool armored = obj.value("armor").toBool(false);
    return formatInspectionReport(stanzas, pqFlag, armored);
}

QStringList AgeEngine::activeNetworkInterfaces() {
    struct ifaddrs *ifaddr = nullptr;
    if (getifaddrs(&ifaddr) != 0 || !ifaddr)
        return {};

    QSet<QString> active;
    for (struct ifaddrs *ifa = ifaddr; ifa != nullptr; ifa = ifa->ifa_next) {
        if (!ifa->ifa_addr)
            continue;
        const unsigned int flags = ifa->ifa_flags;
        if ((flags & IFF_UP) == 0 || (flags & IFF_RUNNING) == 0 || (flags & IFF_LOOPBACK) != 0)
            continue;

        const QString name = QString::fromLocal8Bit(ifa->ifa_name);
        if (name.startsWith("docker") || name.startsWith("br-") || name.startsWith("veth") || name.startsWith("virbr"))
            continue;

        const int family = ifa->ifa_addr->sa_family;
        if (family == AF_INET) {
            const auto *sin = reinterpret_cast<const struct sockaddr_in *>(ifa->ifa_addr);
            const uint32_t ip = ntohl(sin->sin_addr.s_addr);
            if ((ip & 0xFFFF0000u) != 0xA9FE0000u && ip != 0)
                active.insert(name);
        } else if (family == AF_INET6) {
            const auto *sin6 = reinterpret_cast<const struct sockaddr_in6 *>(ifa->ifa_addr);
            const uint8_t b0 = sin6->sin6_addr.s6_addr[0];
            const uint8_t b1 = sin6->sin6_addr.s6_addr[1];
            const bool isLinkLocal = (b0 == 0xFE) && ((b1 & 0xC0) == 0x80);
            if (!isLinkLocal)
                active.insert(name);
        }
    }
    freeifaddrs(ifaddr);

    QStringList sorted = active.values();
    sorted.sort();
    return sorted;
}
