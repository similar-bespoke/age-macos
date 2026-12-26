#pragma once

// Adapted from Omacut's FilePicker (https://github.com/omacom/omacut),
// Copyright (c) David Heinemeier Hansson, MIT License.

#include <QObject>
#include <QString>

class FilePicker : public QObject {
    Q_OBJECT

public:
    explicit FilePicker(QObject *parent = nullptr) : QObject(parent) {}
    virtual ~FilePicker() = default;

    virtual void openFile(const QString &tag, const QString &title, const QString &currentFolder = {}) = 0;
    virtual void openDirectory(const QString &tag, const QString &title, const QString &currentFolder = {}) = 0;
    virtual void saveFile(const QString &tag, const QString &title, const QString &suggestedPath) = 0;

signals:
    void fileSelected(const QString &tag, const QString &localPath);
    void failed(const QString &message);
};
