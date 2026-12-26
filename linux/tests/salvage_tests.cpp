#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickItem>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QTemporaryDir>
#include <QtTest>

#include <sys/stat.h>

#include "age_engine.h"
#include "backend.h"
#include "bip39.h"
#include "bip39_wordlist.h"
#include "filepicker.h"
#include "passphrase_strength.h"
#include "theme.h"
#include "translator.h"

namespace {

bool writeBytes(const QString &path, const QByteArray &contents) {
    QFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(contents) == contents.size();
}

int lines(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll().count('\n') : 0;
}

QQuickItem *item(QQuickItem *from, const QString &name) {
    for (auto *child : from->childItems()) {
        if (child->objectName() == name)
            return child;
        if (auto *found = item(child, name))
            return found;
    }
    return nullptr;
}

QString fakeHyprctl(const QString &directory) {
    const QString command = directory + "/hyprctl";
    writeBytes(command, "#!/bin/bash\necho >> '" + directory.toUtf8() + "/calls'\ncat '" + directory.toUtf8()
                            + "/response.json'\n");
    QFile::setPermissions(command, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
    return command;
}

QJsonObject readCatalog(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()).object() : QJsonObject();
}

QStringList placeholders(const QString &text) {
    static const QRegularExpression placeholder("%L?(?:[1-9][0-9]?|n)");
    QStringList found;
    for (auto it = placeholder.globalMatch(text); it.hasNext();)
        found << it.next().captured();
    found.sort();
    return found;
}

QMap<QString, bool> translatables(const QString &folder, QStringList *problems) {
    QMap<QString, bool> found;
    for (const QFileInfo &info : QDir(folder).entryInfoList({"*.qml", "*.js", "*.cpp", "*.h"}, QDir::Files)) {
        QFile file(info.filePath());
        if (!file.open(QIODevice::ReadOnly))
            continue;
        const QString code = QString::fromUtf8(file.readAll());
        qsizetype i = 0;
        auto literal = [&](QString *text) {
            const QChar quote = code[i++];
            for (; i < code.size() && code[i] != quote; ++i) {
                if (code[i] == '\\' && i + 1 < code.size()) {
                    const QChar escaped = code[++i];
                    const int digits = escaped == 'u' ? 4 : escaped == 'x' ? 2 : 0;
                    bool hex = false;
                    const ushort unit = code.mid(i + 1, digits).toUShort(&hex, 16);
                    if (digits && hex) {
                        *text += QChar(unit);
                        i += digits;
                    } else {
                        *text += escaped == 'n' ? QChar('\n') : escaped == 't' ? QChar('\t') : escaped;
                    }
                } else {
                    *text += code[i];
                }
            }
            ++i;
        };
        auto skipSpace = [&] {
            while (i < code.size() && code[i].isSpace())
                ++i;
        };
        while (i < code.size()) {
            const QChar c = code[i];
            if (code.mid(i, 2) == "//") {
                i = code.indexOf('\n', i);
                if (i < 0)
                    break;
            } else if (code.mid(i, 2) == "/*") {
                i = code.indexOf("*/", i + 2);
                if (i < 0)
                    break;
                i += 2;
            } else if (c == '"' || c == '\'') {
                QString skipped;
                literal(&skipped);
            } else if (c.isLetter() || c == '_') {
                const qsizetype start = i;
                while (i < code.size() && (code[i].isLetterOrNumber() || code[i] == '_'))
                    ++i;
                const QString word = code.mid(start, i - start);
                skipSpace();
                if ((word != "qsTr" && word != "tr") || i >= code.size() || code[i] != '(')
                    continue;
                ++i;
                skipSpace();
                if (i >= code.size() || (code[i] != '"' && code[i] != '\'')) {
                    *problems << info.fileName() + ": not a literal: " + code.mid(start, 40);
                    continue;
                }
                QString text;
                do {
                    literal(&text);
                    skipSpace();
                } while (i < code.size() && code[i] == '"');
                int depth = 0, commas = 0;
                while (i < code.size()) {
                    const QChar d = code[i];
                    if (d == '"' || d == '\'') {
                        QString skipped;
                        literal(&skipped);
                        continue;
                    }
                    if (d == '(' || d == '[' || d == '{')
                        ++depth;
                    else if ((d == ')' || d == ']' || d == '}') && depth-- == 0)
                        break;
                    else if (d == ',' && depth == 0)
                        ++commas;
                    ++i;
                }
                found[text] = found.value(text) || commas >= 2;
            } else {
                ++i;
            }
        }
    }
    return found;
}

class FakeFilePicker : public FilePicker {
public:
    explicit FakeFilePicker(QObject *parent = nullptr) : FilePicker(parent) {}
    void openFile(const QString &, const QString &, const QString &) override {}
    void openDirectory(const QString &, const QString &, const QString &) override {}
    void saveFile(const QString &, const QString &, const QString &) override {}
};

} // namespace

class SalvAgeTests : public QObject {
    Q_OBJECT

private slots:
    void initTestCase() { QQuickStyle::setStyle("Material"); }

    void bip39WordlistAndTestVectors() {
        QByteArray joined;
        for (const char *w : kBip39EnglishWordlist) {
            joined.append(w);
            joined.append('\n');
        }
        const QByteArray sha = QCryptographicHash::hash(joined, QCryptographicHash::Sha256).toHex();
        QCOMPARE(QString::fromLatin1(sha), QStringLiteral("2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda"));

        // Official BIP-39 256-bit all-zero vector.
        const Bip39Result zeroRes = Bip39Generator::encode256BitEntropy(QByteArray(32, '\0'));
        QVERIFY(zeroRes.ok);
        QCOMPARE(zeroRes.indices.size(), 24);
        QCOMPARE(Bip39Generator::joinPhrase(zeroRes.indices),
                 QStringLiteral("abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon art"));

        // Official BIP-39 256-bit all-0xFF vector.
        const Bip39Result ffRes = Bip39Generator::encode256BitEntropy(QByteArray(32, static_cast<char>(0xFF)));
        QVERIFY(ffRes.ok);
        QCOMPARE(Bip39Generator::joinPhrase(ffRes.indices),
                 QStringLiteral("zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo vote"));

        // Random generation produces 24 valid indices.
        const Bip39Result rnd = Bip39Generator::generate24WordIndices();
        QVERIFY(rnd.ok);
        QCOMPARE(rnd.indices.size(), 24);
        QCOMPARE(Bip39Generator::joinPhrase(rnd.indices).split(' ').size(), 24);
    }

    void bip39DiceRolls() {
        const QString ninetyNineOnes(99, QLatin1Char('1'));
        const DiceRollStats stats = Bip39Generator::diceRollStats(ninetyNineOnes);
        QCOMPARE(stats.validRolls, 99);
        QCOMPARE(stats.invalidCount, 0);
        QVERIFY(stats.estimatedBits > 255.0);

        const Bip39Result pure1 = Bip39Generator::generate24WordIndicesFromDice(ninetyNineOnes, false);
        const Bip39Result pure2 = Bip39Generator::generate24WordIndicesFromDice(ninetyNineOnes, false);
        QVERIFY(pure1.ok);
        QVERIFY(pure2.ok);
        QCOMPARE(pure1.indices, pure2.indices);

        const Bip39Result tooFew = Bip39Generator::generate24WordIndicesFromDice(QStringLiteral("123456"), false);
        QVERIFY(!tooFew.ok);
        const Bip39Result invalid = Bip39Generator::generate24WordIndicesFromDice(ninetyNineOnes + QStringLiteral("7"), false);
        QVERIFY(!invalid.ok);

        const Bip39Result mixed = Bip39Generator::generate24WordIndicesFromDice(ninetyNineOnes, true);
        QVERIFY(mixed.ok);
        QCOMPARE(mixed.indices.size(), 24);
    }

    void passphraseStrengthAndEphemeralDigest() {
        QCOMPARE(PassphraseStrength::evaluate("password123").tier, PassphraseAssessment::Tier::Weak);
        QCOMPARE(PassphraseStrength::evaluate("correct horse battery staple").tier, PassphraseAssessment::Tier::Weak);
        QCOMPARE(PassphraseStrength::evaluate("qwerty1234!").tier, PassphraseAssessment::Tier::Weak);
        QCOMPARE(PassphraseStrength::evaluate("x9#K!m2@Q7$vP4&zR8^wL1%nB6").tier, PassphraseAssessment::Tier::Cryptographic);
        QCOMPARE(PassphraseStrength::evaluate("anything", true).estimatedBits, 256);

        EphemeralPassphraseDigest digest;
        QVERIFY(digest.init(QStringLiteral("quantum-vault-secret-phrase")));
        QVERIFY(digest.isValid());
        QVERIFY(digest.matches(QStringLiteral("quantum-vault-secret-phrase")));
        QVERIFY(!digest.matches(QStringLiteral("quantum-vault-secret-phrasE")));
        digest.wipe();
        QVERIFY(!digest.isValid());
        QVERIFY(!digest.matches(QStringLiteral("quantum-vault-secret-phrase")));
    }

    void ageEngineEndToEndPostQuantumAndPassphrase() {
        const BinaryPaths bins = BinaryPaths::discover();
        QVERIFY2(!bins.age.isEmpty(), "age binary must be installed");
        QVERIFY2(!bins.ageKeygen.isEmpty(), "age-keygen binary must be installed");
        QVERIFY2(!bins.ageInspect.isEmpty(), "age-inspect binary must be installed");

        QTemporaryDir dir;
        QVERIFY(dir.isValid());

        // 1. Generate PQ keypair (0600) and verify prefix.
        const QString pqKeyPath = dir.filePath("pq-key.txt");
        const AgeResult genPQ = AgeEngine::generateKeypair(bins.ageKeygen, pqKeyPath, KeyAlgorithm::PostQuantumHybrid, false);
        QVERIFY2(genPQ.ok, qPrintable(genPQ.errorMessage));
        QVERIFY(genPQ.value.startsWith("age1pq1"));

        struct stat st {};
        QCOMPARE(stat(QFile::encodeName(pqKeyPath).constData(), &st), 0);
        QCOMPARE(st.st_mode & 0777, mode_t(0600));

        // 2. Generate Classic X25519 keypair (0600).
        const QString classicKeyPath = dir.filePath("classic-key.txt");
        const AgeResult genClassic = AgeEngine::generateKeypair(bins.ageKeygen, classicKeyPath, KeyAlgorithm::ClassicX25519, false);
        QVERIFY2(genClassic.ok, qPrintable(genClassic.errorMessage));
        QVERIFY(genClassic.value.startsWith("age1"));
        QVERIFY(!genClassic.value.startsWith("age1pq1"));

        // 3. Encrypt a JSON file with PQ identity, inspect header, decrypt to RAM and to 0600 file with extension inference.
        const QString plainFile = dir.filePath("payload");
        const QByteArray jsonPayload = R"({"vault":"salvage","pq":true})";
        QVERIFY(writeBytes(plainFile, jsonPayload));

        const QString encFile = dir.filePath("payload.age");
        const AgeResult encRes = AgeEngine::encryptWithRecipients(
            bins.age, plainFile, encFile, {}, pqKeyPath, {}, false, false
        );
        QVERIFY2(encRes.ok, qPrintable(encRes.errorMessage));

        // No-overwrite enforcement.
        const AgeResult noOverwrite = AgeEngine::encryptWithRecipients(
            bins.age, plainFile, encFile, {}, pqKeyPath, {}, false, false
        );
        QVERIFY(!noOverwrite.ok);
        QVERIFY(noOverwrite.outputAlreadyExists);

        const auto inspected = AgeEngine::inspectEncryptedFile(encFile, bins.ageInspect);
        QVERIFY(inspected.has_value());
        QCOMPARE(inspected->quantumSafety, QuantumSafety::PostQuantum);
        QVERIFY(inspected->stanzaTypes.contains("mlkem768x25519"));
        QVERIFY(!inspected->isArmored);

        const AgeResult ramDec = AgeEngine::decryptToMemoryWithIdentity(bins.age, encFile, pqKeyPath, {});
        QVERIFY2(ramDec.ok, qPrintable(ramDec.errorMessage));
        QCOMPARE(ramDec.value, QString::fromUtf8(jsonPayload));

        const QString decNoExt = dir.filePath("restored");
        const AgeResult fileDec = AgeEngine::decryptWithIdentity(bins.age, encFile, decNoExt, pqKeyPath, {}, false);
        QVERIFY2(fileDec.ok, qPrintable(fileDec.errorMessage));
        QVERIFY(fileDec.value.endsWith(".json"));
        QCOMPARE(stat(QFile::encodeName(fileDec.value).constData(), &st), 0);
        QCOMPARE(st.st_mode & 0777, mode_t(0600));

        // 4. Direct text encrypt with passphrase + ASCII armor, inspect, decrypt to RAM.
        const QString armoredPath = dir.filePath("note.txt.age.asc");
        const QString note = QStringLiteral("Zero-disk secret note — æøå");
        const QString pass = QStringLiteral("correct-random-7-words-entropy-test");
        const AgeResult txtEnc = AgeEngine::encryptTextWithPassphrase(bins.age, note, armoredPath, pass, true, false);
        QVERIFY2(txtEnc.ok, qPrintable(txtEnc.errorMessage));

        const auto armoredInspect = AgeEngine::inspectEncryptedFile(armoredPath, bins.ageInspect);
        QVERIFY(armoredInspect.has_value());
        QVERIFY(armoredInspect->isArmored);
        QCOMPARE(armoredInspect->stanzaTypes, QStringList{"scrypt"});

        const AgeResult ramPassDec = AgeEngine::decryptToMemoryWithPassphrase(bins.age, armoredPath, pass);
        QVERIFY2(ramPassDec.ok, qPrintable(ramPassDec.errorMessage));
        QCOMPARE(ramPassDec.value, note);

        // 5. Reject control characters in passphrase.
        const AgeResult badPass = AgeEngine::encryptTextWithPassphrase(bins.age, note, dir.filePath("bad.age"), "abc\ndef", false, false);
        QVERIFY(!badPass.ok);

        // 6. Protected PQ keypair: cleartext pq-public.txt + encrypted pq-key-encrypted.age.
        const QString vaultDir = dir.filePath("vault");
        QVERIFY(QDir().mkpath(vaultDir));
        const QString keyPass = QStringLiteral("vault-master-passphrase-2026-test");
        const ProtectedKeypairOpResult prot = AgeEngine::generateProtectedKeypair(
            bins.age, bins.ageKeygen, vaultDir, keyPass, KeyAlgorithm::PostQuantumHybrid, false
        );
        QVERIFY2(prot.ok, qPrintable(prot.errorMessage));
        QVERIFY(prot.result.publicKey.startsWith("age1pq1"));
        QVERIFY(QFileInfo::exists(prot.result.publicKeyPath));
        QVERIFY(AgeEngine::isEncryptedIdentityFile(prot.result.encryptedPrivateKeyPath));

        const QString sealed = dir.filePath("sealed.age");
        const AgeResult sealRes = AgeEngine::encryptTextWithRecipients(
            bins.age, QStringLiteral("protected-key-roundtrip"), sealed, {}, prot.result.publicKeyPath, {}, false, false
        );
        QVERIFY2(sealRes.ok, qPrintable(sealRes.errorMessage));

        const AgeResult unsealRes = AgeEngine::decryptToMemoryWithIdentity(
            bins.age, sealed, prot.result.encryptedPrivateKeyPath, keyPass
        );
        QVERIFY2(unsealRes.ok, qPrintable(unsealRes.errorMessage));
        QCOMPARE(unsealRes.value, QStringLiteral("protected-key-roundtrip"));
    }

    void themeFallsBack() {
        QTemporaryDir dir;
        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QColor("#FFD60A"));
        QCOMPARE(theme.accentForeground(), QColor("black"));
        QVERIFY(!theme.light());
        QCOMPARE(theme.radius(), 0);
    }

    void themeReadsThePalette() {
        QTemporaryDir dir;
        QVERIFY(QDir(dir.path()).mkpath("theme"));
        QVERIFY(writeBytes(dir.path() + "/theme/colors.toml", "mode = \"light\"\n"
                                                               "theme_type = \"dark\"\n"
                                                               "accent = \"#112233\"\n"
                                                               "bg = #fafafa # paper\n"
                                                               "foreground = '#202020'\n"
                                                               "color1 = \"#aa0000\"\n"));

        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QColor("#112233"));
        QCOMPARE(theme.accentForeground(), QColor("white"));
        QCOMPARE(theme.background(), QColor("#fafafa"));
        QCOMPARE(theme.foreground(), QColor("#202020"));
        QCOMPARE(theme.colors().value("red").value<QColor>(), QColor("#aa0000"));
        QVERIFY(theme.light());
    }

    void themeAsksHyprlandAgainOnlyWhenItReloads() {
        QTemporaryDir dir, hypr;
        const QString command = fakeHyprctl(hypr.path());
        QVERIFY(writeBytes(hypr.filePath("response.json"), "{\"int\":4}"));
        QLocalServer events;
        QVERIFY(events.listen(hypr.filePath("events.sock")));

        Theme theme(dir.path(), nullptr, command, events.fullServerName());
        QTRY_VERIFY(events.hasPendingConnections());
        QLocalSocket *hyprland = events.nextPendingConnection();
        QTRY_COMPARE(lines(hypr.filePath("calls")), 2);
        QTRY_COMPARE(theme.radius(), 4);

        QVERIFY(writeBytes(hypr.filePath("response.json"), "{\"int\":10}"));
        QTest::qWait(300);
        QCOMPARE(lines(hypr.filePath("calls")), 2);
        hyprland->write("activewindow>>kitty,~\nconfigrel");
        hyprland->flush();
        QTest::qWait(100);
        QCOMPARE(lines(hypr.filePath("calls")), 2);
        hyprland->write("oaded>>\n");
        QTRY_COMPARE(theme.radius(), 10);
        QCOMPARE(lines(hypr.filePath("calls")), 3);
    }

    void themeReachesHyprlandOnceItListens() {
        QTemporaryDir dir, hypr;
        const QString command = fakeHyprctl(hypr.path());
        QVERIFY(writeBytes(hypr.filePath("response.json"), "{\"int\":4}"));
        Theme theme(dir.path(), nullptr, command, hypr.filePath("events.sock"));
        QTRY_COMPARE(theme.radius(), 4);

        QVERIFY(writeBytes(hypr.filePath("response.json"), "{\"int\":8}"));
        QLocalServer events;
        QVERIFY(events.listen(hypr.filePath("events.sock")));
        QTRY_VERIFY_WITH_TIMEOUT(events.hasPendingConnections(), 5000);
        QTRY_COMPARE(theme.radius(), 8);
    }

    void translatorFallsBackToEnglish() {
        QTemporaryDir dir;
        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("en"));
        QVERIFY(translator.translate("Main", "Save").isNull());
    }

    void translatorFollowsTheLanguageFile() {
        QTemporaryDir dir;
        QVERIFY(writeBytes(dir.path() + "/language", "pt-BR\n"));
        QVERIFY(writeBytes(dir.path() + "/pt.json", R"({"Save": "Guardar", "Open": "Abrir"})"));
        QVERIFY(writeBytes(dir.path() + "/pt-BR.json", R"({"Save": "Salvar"})"));

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("pt-BR"));
        QCOMPARE(translator.translate("Main", "Save"), QString("Salvar"));
        QCOMPARE(translator.translate("Main", "Open"), QString("Abrir"));
        QVERIFY(translator.translate("Main", "Quit").isNull());
    }

    void translatorSeesAFirstPick() {
        QTemporaryDir dir;
        QVERIFY(writeBytes(dir.path() + "/da.json", R"({"Save": "Gem"})"));
        Translator translator(dir.path() + "/omarchy/language", dir.path());
        QVERIFY(QDir(dir.path()).mkpath("omarchy"));
        QVERIFY(writeBytes(dir.path() + "/omarchy/language", "da\n"));
        QTRY_COMPARE(translator.translate("Main", "Save"), QString("Gem"));
    }

    void translatorPicksPluralForms() {
        QTemporaryDir dir;
        QVERIFY(writeBytes(dir.path() + "/language", "ru\n"));
        QVERIFY(writeBytes(dir.path() + "/en.json", R"({"%n clips": {"one": "%n clip", "other": "%n clips"},
                                                        "%n files": {"one": "%n file", "other": "%n files"}})"));
        QVERIFY(writeBytes(dir.path() + "/ru.json", R"({"%n clips": {"one": "%n клип", "few": "%n клипа", "many": "%n клипов", "other": "%n клипа"}})"));

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 21), QString("%n клип"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 22), QString("%n клипа"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 25), QString("%n клипов"));
        QCOMPARE(translator.translate("Main", "%n files", nullptr, 21), QString("%n files"));
    }

    void englishCatalogListsEveryString() {
        const QString sources = QFileInfo(QFINDTESTDATA("../src/Main.qml")).absolutePath();
        QStringList problems;
        const QMap<QString, bool> used = translatables(sources, &problems);
        const QJsonObject english = readCatalog(sources + "/i18n/en.json");
        for (auto it = used.begin(); it != used.end(); ++it) {
            const QJsonValue value = english.value(it.key());
            if (value.isUndefined())
                problems << "missing from en.json: " + it.key();
            else if (it.value() && (value.toObject().keys() != QStringList{"one", "other"}
                                    || value.toObject().value("other").toString() != it.key()))
                problems << "counted, so needs its one and other forms: " + it.key();
            else if (!it.value() && value.toString() != it.key())
                problems << "should be itself: " + it.key();
        }
        for (const QString &key : english.keys())
            if (!used.contains(key))
                problems << "in en.json but no source translates it: " + key;
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join('\n')));
    }

    void catalogsMatchTheEnglishOne() {
        const QString folder = QFileInfo(QFINDTESTDATA("../src/i18n/en.json")).absolutePath();
        const QJsonObject english = readCatalog(folder + "/en.json");
        QStringList problems;
        for (const QFileInfo &file : QDir(folder).entryInfoList({"*.json"}, QDir::Files)) {
            const QString code = file.completeBaseName();
            const QJsonObject catalog = readCatalog(file.filePath());
            if (catalog.isEmpty())
                problems << code + ": not a JSON object, or empty";
            QSet<QString> categories{"other", Translator::pluralCategory(code, 1000000)};
            for (long long n = 0; n <= 1000; ++n)
                categories << Translator::pluralCategory(code, n);
            for (auto it = catalog.begin(); it != catalog.end(); ++it) {
                const QString where = code + ": " + it.key() + ": ";
                const QJsonValue source = english.value(it.key());
                if (source.isUndefined()) {
                    problems << where + "not in en.json";
                } else if (source.isString()) {
                    if (!it.value().isString() || it.value().toString().isEmpty())
                        problems << where + "needs a translation";
                    else if (placeholders(it.value().toString()) != placeholders(it.key()))
                        problems << where + "has other placeholders than the English";
                } else {
                    const QJsonObject forms = it.value().toObject();
                    const QStringList wanted = placeholders(source.toObject().value("other").toString());
                    for (const QString &category : categories)
                        if (forms.value(category).toString().isEmpty())
                            problems << where + "needs its " + category + " form";
                    for (auto form = forms.begin(); form != forms.end(); ++form) {
                        const QStringList has = placeholders(form.value().toString());
                        QStringList needed = wanted;
                        if (form.key() != "other")
                            needed.removeIf([&](const QString &p) { return p.endsWith('n') && !has.contains(p); });
                        if (has != needed)
                            problems << where + form.key() + " has other placeholders than the English";
                    }
                }
            }
        }
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join('\n')));
    }

    void windowLoadsAndAnswersTheKeyboard() {
        QTemporaryDir dir;
        Translator translator(dir.path() + "/language");
        QCoreApplication::installTranslator(&translator);
        Theme theme(dir.path());
        FakeFilePicker picker;
        Backend backend(&picker);

        QQmlApplicationEngine engine;
        QStringList warnings;
        connect(&engine, &QQmlEngine::warnings, this, [&](const QList<QQmlError> &errors) {
            for (const auto &error : errors)
                warnings << error.toString();
        });
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.load(QUrl("qrc:/Main.qml"));
        QVERIFY(!engine.rootObjects().isEmpty());
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));

        // Navigate tabs with keyboard shortcuts.
        QCOMPARE(backend.activePage(), 0);
        QTest::keyClick(window, Qt::Key_2);
        QTRY_COMPARE(backend.activePage(), 1);
        QTest::keyClick(window, Qt::Key_3);
        QTRY_COMPARE(backend.activePage(), 2);
        QTest::keyClick(window, Qt::Key_1);
        QTRY_COMPARE(backend.activePage(), 0);

        // Primary button caption reads on the accent.
        auto *encBtn = item(window->contentItem(), "encryptPrimaryButton");
        QVERIFY(encBtn);
        QCOMPARE(encBtn->property("contentItem").value<QQuickItem *>()->property("color").value<QColor>(),
                 theme.accentForeground());

        // Switch to passphrase mode, generate 24-word BIP-39, and wipe via Ctrl+Shift+K.
        backend.setEncMethodMode(1);
        backend.generateBip39();
        QVERIFY(backend.encMnemonicVisible());
        QCOMPARE(backend.encStrengthBits(), 256);

        QTest::keyClick(window, Qt::Key_K, Qt::ControlModifier | Qt::ShiftModifier);
        QTRY_VERIFY(!backend.encMnemonicVisible());
        QVERIFY(backend.encPassphrase().isEmpty());

        // Help overlay opens on ? and closes on Escape.
        auto *help = window->findChild<QObject *>("help");
        QVERIFY(help);
        QTest::keyClick(window, '?');
        QTRY_VERIFY(help->property("opened").toBool());
        QTest::keyClick(window, Qt::Key_Escape);
        QTRY_VERIFY(!help->property("visible").toBool());

        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join('\n')));
        QCoreApplication::removeTranslator(&translator);
    }
};

QTEST_MAIN(SalvAgeTests)
#include "salvage_tests.moc"
