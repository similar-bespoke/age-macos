#pragma once

#include <QByteArray>
#include <QList>
#include <QString>
#include <QStringList>

struct DiceRollStats {
    int validRolls = 0;
    int invalidCount = 0;
    double estimatedBits = 0.0;
};

struct Bip39Result {
    bool ok = false;
    QString errorMessage;
    QList<int> indices;
};

class Bip39Generator {
public:
    static constexpr int kMinimumDiceRolls = 99; // 99 * log2(6) = 255.91 bits

    static Bip39Result generate24WordIndices();
    static Bip39Result generate24WordIndicesFromDice(const QString &rawInput, bool mixWithOSRandom);
    static Bip39Result encode256BitEntropy(const QByteArray &entropy);
    static DiceRollStats diceRollStats(const QString &rawInput);
    static QString joinPhrase(const QList<int> &indices);
    static QString formatWalletGrid(const QList<int> &indices);
    static QString formatWalletGrid(const QStringList &words);
    static QString wordAt(int index);
    static int indexOfWord(const QString &word);
};
