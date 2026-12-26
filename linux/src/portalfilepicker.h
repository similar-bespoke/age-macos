#pragma once

// Adapted from Omacut's PortalFilePicker (https://github.com/omacom/omacut),
// Copyright (c) David Heinemeier Hansson, MIT License.
// Survives a portal that stops answering or is replaced mid-dialog.

#include <QVariantMap>

#include "filepicker.h"

class QDBusPendingCallWatcher;

class PortalFilePicker : public FilePicker {
    Q_OBJECT

public:
    explicit PortalFilePicker(QObject *parent = nullptr);
    ~PortalFilePicker() override;

    void openFile(const QString &tag, const QString &title, const QString &currentFolder = {}) override;
    void openDirectory(const QString &tag, const QString &title, const QString &currentFolder = {}) override;
    void saveFile(const QString &tag, const QString &title, const QString &suggestedPath) override;

private slots:
    void handleResponse(uint response, const QVariantMap &results);

private:
    void requestFile(const QString &method, const QString &title, QVariantMap options, const QString &tag);
    bool connectToRequestPath(const QString &path);
    void clearPending();
    void closePendingRequest();

    QString m_pendingPath;
    QString m_pendingTag;
    int m_pendingGeneration = 0;
    QDBusPendingCallWatcher *m_pendingWatcher = nullptr;
};
