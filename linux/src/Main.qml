import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win
    width: 980
    height: 760
    minimumWidth: 760
    minimumHeight: 580
    visible: true
    title: "SalvAge"
    color: theme.background

    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    readonly property bool rightToLeft: Qt.application.layoutDirection === Qt.RightToLeft
    readonly property bool typing: dialogs.anyOpen
        || (activeFocusItem !== null && (activeFocusItem instanceof TextInput || activeFocusItem instanceof TextEdit))

    // Shortcuts that always work
    Shortcut { sequence: "Ctrl+1"; onActivated: backend.activePage = 0 }
    Shortcut { sequence: "Ctrl+2"; onActivated: backend.activePage = 1 }
    Shortcut { sequence: "Ctrl+3"; onActivated: backend.activePage = 2 }
    Shortcut { sequence: "Ctrl+Shift+K"; onActivated: backend.wipeAllSensitiveData(true) }
    Shortcut { sequence: "F1"; onActivated: dialogs.toggleHelp() }
    Shortcut { sequence: "Ctrl+?"; onActivated: dialogs.toggleHelp() }
    Shortcut { sequence: "Ctrl+Q"; onActivated: Qt.quit() }

    // Single-key shortcuts disabled while typing into a field or dialog
    Shortcut { sequence: "1"; enabled: !win.typing; onActivated: backend.activePage = 0 }
    Shortcut { sequence: "2"; enabled: !win.typing; onActivated: backend.activePage = 1 }
    Shortcut { sequence: "3"; enabled: !win.typing; onActivated: backend.activePage = 2 }
    Shortcut { sequence: "?"; enabled: !win.typing; onActivated: dialogs.toggleHelp() }
    Shortcut { sequence: "Q"; enabled: !win.typing; onActivated: Qt.quit() }
    Shortcut { sequence: "Escape"; enabled: dialogs.anyOpen; onActivated: dialogs.closeAll() }

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: win.rightToLeft
        LayoutMirroring.childrenInherit: true

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // MARK: - Sidebar
            Rectangle {
                Layout.preferredWidth: 232
                Layout.fillHeight: true
                color: theme.colors.lighter_background || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.04)

                Rectangle {
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    width: 1
                    color: theme.colors.selection || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.14)
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 14

                    // Brand header
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Image {
                            Layout.preferredWidth: 36
                            Layout.preferredHeight: 36
                            source: "qrc:/salvage.svg"
                            sourceSize: Qt.size(72, 72)
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            RowLayout {
                                spacing: 6
                                Label {
                                    text: "SalvAge"
                                    font.pixelSize: 16
                                    font.bold: true
                                }
                                Rectangle {
                                    Layout.preferredHeight: 18
                                    Layout.preferredWidth: verText.implicitWidth + 10
                                    radius: Math.min(4, theme.radius)
                                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.2)
                                    Label {
                                        id: verText
                                        anchors.centerIn: parent
                                        text: "v1.0"
                                        font.family: "monospace"
                                        font.pixelSize: 10
                                        font.bold: true
                                        color: theme.accent
                                    }
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                text: qsTr("Post-Quantum age Vault")
                                font.pixelSize: 11
                                color: theme.colors.muted || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.65)
                                elide: Text.ElideRight
                            }
                        }
                    }

                    // Navigation buttons
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: [
                                { index: 0, obj: "navEncrypt", title: qsTr("Encrypt"), sub: qsTr("PQ ML-KEM + ChaCha20") },
                                { index: 1, obj: "navDecrypt", title: qsTr("Decrypt"), sub: qsTr("Zero-disk and inspect") },
                                { index: 2, obj: "navKeychain", title: qsTr("Keychain"), sub: qsTr("PQ and X25519 keys") }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool selected: backend.activePage === modelData.index

                                objectName: modelData.obj
                                Layout.fillWidth: true
                                Layout.preferredHeight: 50
                                radius: theme.radius
                                color: selected
                                    ? theme.accent
                                    : (navMouse.containsMouse ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.08) : "transparent")

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    anchors.topMargin: 7
                                    anchors.bottomMargin: 7
                                    spacing: 1

                                    Label {
                                        Layout.fillWidth: true
                                        text: modelData.title
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                        color: selected ? theme.accentForeground : theme.foreground
                                        elide: Text.ElideRight
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: modelData.sub
                                        font.pixelSize: 11
                                        color: selected
                                            ? Qt.rgba(theme.accentForeground.r, theme.accentForeground.g, theme.accentForeground.b, 0.8)
                                            : (theme.colors.muted || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.65))
                                        elide: Text.ElideRight
                                    }
                                }

                                MouseArea {
                                    id: navMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: backend.activePage = modelData.index
                                }
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    // Wipe RAM quick action
                    SalvageButton {
                        Layout.fillWidth: true
                        text: qsTr("Wipe RAM Buffers")
                        variant: "danger"
                        onClicked: backend.wipeAllSensitiveData(true)
                    }

                    // Engine status footer card
                    SalvageCard {
                        Layout.fillWidth: true
                        cardPadding: 10
                        cardSpacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Rectangle {
                                Layout.preferredWidth: 8
                                Layout.preferredHeight: 8
                                radius: 4
                                color: backend.hasAge
                                    ? (theme.colors.green || theme.accent)
                                    : (theme.colors.yellow || "#D97706")
                            }

                            Label {
                                objectName: "engineLabel"
                                Layout.fillWidth: true
                                text: backend.ageVersion
                                font.family: "monospace"
                                font.pixelSize: 11
                                elide: Text.ElideRight
                                ToolTip.visible: engineHover.containsMouse && backend.ageBinaryTooltip.length > 0
                                ToolTip.text: backend.ageBinaryTooltip

                                MouseArea {
                                    id: engineHover
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.NoButton
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            SalvageButton {
                                Layout.fillWidth: true
                                text: qsTr("Recovery Guide")
                                onClicked: dialogs.openRecoveryDialog()
                            }

                            SalvageButton {
                                visible: !backend.hasAge
                                text: qsTr("Locate…")
                                onClicked: backend.locateAge()
                            }
                        }
                    }
                }
            }

            // MARK: - Workspace
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                StackLayout {
                    id: pages
                    objectName: "pages"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    currentIndex: backend.activePage

                    // PAGE 0: ENCRYPT
                    Item {
                        ScrollView {
                            anchors.fill: parent
                            clip: true
                            contentWidth: availableWidth

                            ColumnLayout {
                                width: parent.width - 40
                                x: 20
                                y: 18
                                spacing: 12

                                // Header
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Label {
                                            Layout.fillWidth: true
                                            text: qsTr("Encrypt File or Note")
                                            font.pixelSize: 20
                                            font.bold: true
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: qsTr("Defaults to Post-Quantum ML-KEM-768 + X25519 hybrid encryption.")
                                            font.pixelSize: 12
                                            wrapMode: Text.Wrap
                                            color: theme.colors.muted || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.7)
                                        }
                                    }

                                    Rectangle {
                                        Layout.preferredHeight: 24
                                        Layout.preferredWidth: pqBadge.implicitWidth + 18
                                        radius: Math.min(4, theme.radius)
                                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.16)
                                        border.width: 1
                                        border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.4)
                                        Label {
                                            id: pqBadge
                                            anchors.centerIn: parent
                                            text: qsTr("PQ Default")
                                            font.pixelSize: 11
                                            font.weight: Font.DemiBold
                                            color: theme.accent
                                        }
                                    }
                                }

                                // Source & Output card
                                SalvageCard {
                                    Layout.fillWidth: true

                                    SalvageSegment {
                                        Layout.fillWidth: true
                                        items: [qsTr("File Input"), qsTr("Direct Text (No Disk)")]
                                        selectedIndex: backend.encSourceMode
                                        onSelectionChanged: function(idx) { backend.encSourceMode = idx }
                                    }

                                    SalvageDropWell {
                                        Layout.fillWidth: true
                                        visible: backend.encSourceMode === 0
                                        path: backend.encInputPath
                                        placeholder: qsTr("Drop a file here or click Browse…")
                                        onPathEdited: function(p) { backend.encInputPath = p }
                                        onFileDropped: function(u) { backend.setEncryptInputFromDrop(u) }
                                        onBrowseClicked: backend.browseEncryptInput()
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: backend.encSourceMode === 1
                                        spacing: 6

                                        RowLayout {
                                            Layout.fillWidth: true
                                            Label {
                                                Layout.fillWidth: true
                                                text: qsTr("PLAINTEXT RAM BUFFER (NEVER WRITTEN TO DISK)")
                                                font.pixelSize: 10
                                                font.bold: true
                                                color: theme.colors.muted || theme.foreground
                                                elide: Text.ElideRight
                                            }
                                            SalvageButton {
                                                text: qsTr("Paste")
                                                onClicked: backend.pasteIntoEncryptText()
                                            }
                                            SalvageButton {
                                                text: qsTr("Clear Text")
                                                variant: "danger"
                                                onClicked: backend.clearEncryptText(true)
                                            }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 90
                                            radius: theme.radius
                                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.04)
                                            border.width: 1
                                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.16)

                                            ScrollView {
                                                anchors.fill: parent
                                                anchors.margins: 6
                                                clip: true
                                                TextArea {
                                                    text: backend.encPlaintext
                                                    wrapMode: TextArea.Wrap
                                                    font.family: "monospace"
                                                    font.pixelSize: 12
                                                    color: theme.foreground
                                                    placeholderText: qsTr("Type or paste sensitive text directly in memory…")
                                                    background: Item {}
                                                    onTextChanged: if (text !== backend.encPlaintext) backend.encPlaintext = text
                                                }
                                            }
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        SalvageField {
                                            Layout.fillWidth: true
                                            text: backend.encOutputPath
                                            placeholderText: qsTr("Destination .age file path")
                                            font.family: "monospace"
                                            font.pixelSize: 12
                                            onTextEdited: backend.encOutputPath = text
                                        }

                                        SalvageButton {
                                            text: qsTr("Save As…")
                                            onClicked: backend.browseEncryptOutput()
                                        }
                                    }

                                    SalvageSegment {
                                        Layout.fillWidth: true
                                        items: [qsTr("Binary (.age)"), qsTr("ASCII Armor (-a PEM)")]
                                        selectedIndex: backend.encArmor ? 1 : 0
                                        onSelectionChanged: function(idx) { backend.encArmor = (idx === 1) }
                                    }
                                }

                                // Credential & Cipher Telemetry card
                                SalvageCard {
                                    Layout.fillWidth: true

                                    SalvageSegment {
                                        Layout.fillWidth: true
                                        items: [qsTr("Post-Quantum / Key (Default)"), qsTr("Passphrase (scrypt)")]
                                        selectedIndex: backend.encMethodMode
                                        onSelectionChanged: function(idx) { backend.encMethodMode = idx }
                                    }

                                    // Key / Recipients mode
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: backend.encMethodMode === 0
                                        spacing: 8

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8

                                            SalvageField {
                                                Layout.fillWidth: true
                                                text: backend.encRecipientsFile
                                                placeholderText: qsTr("Identity (-i key.txt) or recipients file (-R)…")
                                                font.family: "monospace"
                                                font.pixelSize: 12
                                                onTextEdited: backend.encRecipientsFile = text
                                            }

                                            SalvageButton {
                                                text: qsTr("Browse…")
                                                onClicked: backend.browseRecipientsFile()
                                            }

                                            SalvageButton {
                                                text: qsTr("New PQ Key…")
                                                enabled: !backend.busy && backend.hasKeygen
                                                onClicked: backend.quickCreatePQKey()
                                            }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 62
                                            radius: theme.radius
                                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.04)
                                            border.width: 1
                                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.16)

                                            ScrollView {
                                                anchors.fill: parent
                                                anchors.margins: 6
                                                clip: true
                                                TextArea {
                                                    text: backend.encRecipientsText
                                                    wrapMode: TextArea.WrapAnywhere
                                                    font.family: "monospace"
                                                    font.pixelSize: 11
                                                    color: theme.foreground
                                                    placeholderText: qsTr("Or paste public recipient keys — one per line (age1pq1…)")
                                                    background: Item {}
                                                    onTextChanged: if (text !== backend.encRecipientsText) backend.encRecipientsText = text
                                                }
                                            }
                                        }
                                    }

                                    // Passphrase (scrypt) mode
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: backend.encMethodMode === 1
                                        spacing: 8

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8
                                            Label {
                                                Layout.fillWidth: true
                                                text: qsTr("PASSPHRASE OR 24-WORD BIP-39")
                                                font.pixelSize: 10
                                                font.bold: true
                                                color: theme.colors.muted || theme.foreground
                                                elide: Text.ElideRight
                                            }
                                            SalvageButton {
                                                objectName: "genBip39Button"
                                                text: qsTr("Generate 24-Word")
                                                onClicked: backend.generateBip39()
                                            }
                                            SalvageButton {
                                                text: qsTr("Dice Roll…")
                                                onClicked: dialogs.openDiceDialog()
                                            }
                                        }

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 10

                                            SalvageField {
                                                Layout.fillWidth: true
                                                echoMode: TextInput.Password
                                                text: backend.encPassphrase
                                                placeholderText: qsTr("Enter passphrase or generate 24 words…")
                                                onTextEdited: backend.encPassphrase = text
                                            }

                                            SalvageField {
                                                Layout.fillWidth: true
                                                echoMode: TextInput.Password
                                                text: backend.encConfirmPassphrase
                                                placeholderText: qsTr("Confirm passphrase…")
                                                onTextEdited: backend.encConfirmPassphrase = text
                                            }
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            visible: backend.encPassphraseMismatch
                                            text: qsTr("Passphrases do not match")
                                            font.pixelSize: 11
                                            font.bold: true
                                            color: theme.colors.red || "#DC2626"
                                        }

                                        // Strength meter
                                        ColumnLayout {
                                            id: strengthBox
                                            Layout.fillWidth: true
                                            visible: backend.encStrengthVisible
                                            spacing: 4

                                            readonly property color strengthColor: {
                                                if (backend.encStrengthTier === 0) return theme.colors.red || "#DC2626"
                                                if (backend.encStrengthTier === 1) return theme.colors.yellow || "#D97706"
                                                return theme.colors.green || theme.accent
                                            }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                Label {
                                                    text: backend.encStrengthLabel
                                                    font.pixelSize: 11
                                                    font.bold: true
                                                    color: strengthBox.strengthColor
                                                }
                                                Item { Layout.fillWidth: true }
                                            }

                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 5
                                                radius: Math.min(3, theme.radius)
                                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.12)

                                                Rectangle {
                                                    anchors.left: parent.left
                                                    anchors.top: parent.top
                                                    anchors.bottom: parent.bottom
                                                    width: parent.width * Math.min(1.0, Math.max(0.08, backend.encStrengthBits / 128.0))
                                                    radius: parent.radius
                                                    color: strengthBox.strengthColor
                                                }
                                            }

                                            Label {
                                                Layout.fillWidth: true
                                                wrapMode: Text.Wrap
                                                font.pixelSize: 11
                                                color: theme.colors.muted || theme.foreground
                                                text: backend.encStrengthDetail
                                            }
                                        }

                                        // Ephemeral 24-word wallet backup grid
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            visible: backend.encMnemonicVisible
                                            spacing: 6

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 8

                                                Label {
                                                    Layout.fillWidth: true
                                                    text: backend.encMnemonicCountdownText
                                                    font.pixelSize: 11
                                                    font.bold: true
                                                    color: theme.colors.yellow || "#D97706"
                                                    elide: Text.ElideRight
                                                }

                                                CheckBox {
                                                    text: qsTr("Display only")
                                                    checked: backend.encNoClipboard
                                                    onToggled: backend.encNoClipboard = checked
                                                }

                                                SalvageButton {
                                                    visible: !backend.encNoClipboard
                                                    text: qsTr("Copy")
                                                    onClicked: backend.copyMnemonic()
                                                }

                                                SalvageButton {
                                                    text: qsTr("Hide")
                                                    variant: "danger"
                                                    onClicked: backend.hideMnemonic(false)
                                                }
                                            }

                                            Label {
                                                Layout.fillWidth: true
                                                visible: backend.encMnemonicNetworkWarning.length > 0
                                                wrapMode: Text.Wrap
                                                font.pixelSize: 11
                                                font.weight: Font.DemiBold
                                                color: theme.colors.yellow || "#D97706"
                                                text: backend.encMnemonicNetworkWarning
                                            }

                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 120
                                                radius: theme.radius
                                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.05)
                                                border.width: 1
                                                border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.35)

                                                ScrollView {
                                                    anchors.fill: parent
                                                    anchors.margins: 8
                                                    clip: true
                                                    TextArea {
                                                        readOnly: true
                                                        selectByMouse: !backend.encNoClipboard
                                                        font.family: "monospace"
                                                        font.pixelSize: 12
                                                        color: theme.foreground
                                                        background: Item {}
                                                        text: backend.encMnemonicGrid
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    SalvageCipherBox {
                                        Layout.fillWidth: true
                                        sectionTitle: backend.encCipherInspected
                                            ? qsTr("DETECTED HEADER METADATA (AGE-INSPECT)")
                                            : qsTr("ACTIVE CRYPTOGRAPHY (PRE-ENCRYPT)")
                                        badgeTitle: backend.encCipherBadge
                                        safety: backend.encCipherSafety
                                        wrappingDetail: backend.encCipherWrapping
                                        payloadDetail: backend.encCipherPayload
                                        encodingDetail: backend.encCipherEncoding
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Item { Layout.fillWidth: true }
                                        SalvageButton {
                                            objectName: "encryptPrimaryButton"
                                            variant: "primary"
                                            enabled: !backend.busy && backend.hasAge && backend.encPassphraseReady
                                            text: {
                                                if (backend.encMethodMode === 0)
                                                    return backend.encSourceMode === 1 ? qsTr("Encrypt Text (PQ / Key)") : qsTr("Encrypt File (PQ / Key)")
                                                return backend.encSourceMode === 1 ? qsTr("Encrypt Text (scrypt)") : qsTr("Encrypt File (scrypt)")
                                            }
                                            onClicked: backend.encryptClicked()
                                        }
                                    }
                                }

                                Item { Layout.preferredHeight: 16 }
                            }
                        }
                    }

                    // PAGE 1: DECRYPT
                    Item {
                        ScrollView {
                            anchors.fill: parent
                            clip: true
                            contentWidth: availableWidth

                            ColumnLayout {
                                width: parent.width - 40
                                x: 20
                                y: 18
                                spacing: 12

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Label {
                                            Layout.fillWidth: true
                                            text: qsTr("Decrypt Archive")
                                            font.pixelSize: 20
                                            font.bold: true
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: qsTr("Inspects cipher stanzas automatically and streams plaintext straight to RAM.")
                                            font.pixelSize: 12
                                            wrapMode: Text.Wrap
                                            color: theme.colors.muted || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.7)
                                        }
                                    }

                                    Rectangle {
                                        Layout.preferredHeight: 24
                                        Layout.preferredWidth: ramBadge.implicitWidth + 18
                                        radius: Math.min(4, theme.radius)
                                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.16)
                                        border.width: 1
                                        border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.4)
                                        Label {
                                            id: ramBadge
                                            anchors.centerIn: parent
                                            text: qsTr("No SSD Trace")
                                            font.pixelSize: 11
                                            font.weight: Font.DemiBold
                                            color: theme.accent
                                        }
                                    }
                                }

                                SalvageCard {
                                    Layout.fillWidth: true

                                    SalvageSegment {
                                        Layout.fillWidth: true
                                        items: [qsTr("RAM Viewer (No Disk)"), qsTr("Decrypt to File (0600)")]
                                        selectedIndex: backend.decDestinationMode
                                        onSelectionChanged: function(idx) { backend.decDestinationMode = idx }
                                    }

                                    SalvageDropWell {
                                        Layout.fillWidth: true
                                        path: backend.decInputPath
                                        placeholder: qsTr("Drop an .age file here or click Browse…")
                                        onPathEdited: function(p) { backend.decInputPath = p }
                                        onFileDropped: function(u) { backend.setDecryptInputFromDrop(u) }
                                        onBrowseClicked: backend.browseDecryptInput()
                                    }

                                    SalvageCipherBox {
                                        Layout.fillWidth: true
                                        visible: backend.decCipherVisible
                                        sectionTitle: qsTr("DETECTED HEADER METADATA (AGE-INSPECT)")
                                        badgeTitle: backend.decCipherBadge
                                        safety: backend.decCipherSafety
                                        wrappingDetail: backend.decCipherWrapping
                                        payloadDetail: backend.decCipherPayload
                                        encodingDetail: backend.decCipherEncoding
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        visible: backend.decDestinationMode === 1
                                        spacing: 8

                                        SalvageField {
                                            Layout.fillWidth: true
                                            text: backend.decOutputPath
                                            placeholderText: qsTr("Decrypted output file path")
                                            font.family: "monospace"
                                            font.pixelSize: 12
                                            onTextEdited: backend.decOutputPath = text
                                        }

                                        SalvageButton {
                                            text: qsTr("Save As…")
                                            onClicked: backend.browseDecryptOutput()
                                        }
                                    }

                                    SalvageSegment {
                                        Layout.fillWidth: true
                                        items: [qsTr("Identity Key File (PQ / X25519)"), qsTr("Passphrase (scrypt)")]
                                        selectedIndex: backend.decMethodMode
                                        onSelectionChanged: function(idx) { backend.decMethodMode = idx }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        visible: backend.decMethodMode === 0
                                        spacing: 8

                                        SalvageField {
                                            Layout.fillWidth: true
                                            text: backend.decIdentityPath
                                            placeholderText: qsTr("Path to secret key file (AGE-SECRET-KEY-PQ-1… or encrypted .age)")
                                            font.family: "monospace"
                                            font.pixelSize: 12
                                            onTextEdited: backend.decIdentityPath = text
                                        }

                                        SalvageButton {
                                            text: qsTr("Browse…")
                                            onClicked: backend.browseIdentityFile()
                                        }
                                    }

                                    SalvageField {
                                        Layout.fillWidth: true
                                        visible: backend.decMethodMode === 1
                                        echoMode: TextInput.Password
                                        text: backend.decPassphrase
                                        placeholderText: qsTr("Enter passphrase to unlock…")
                                        onTextEdited: backend.decPassphrase = text
                                        onAccepted: backend.decryptClicked()
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Item { Layout.fillWidth: true }
                                        SalvageButton {
                                            objectName: "decryptPrimaryButton"
                                            variant: "primary"
                                            enabled: !backend.busy && backend.hasAge
                                            text: backend.decDestinationMode === 0 ? qsTr("Unlock in RAM") : qsTr("Decrypt to File")
                                            onClicked: backend.decryptClicked()
                                        }
                                    }
                                }

                                // RAM Preview & In-Place Editor card
                                SalvageCard {
                                    Layout.fillWidth: true
                                    visible: backend.decPreviewVisible
                                    customBorderColor: theme.accent

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Label {
                                            Layout.fillWidth: true
                                            text: backend.decCountdownText
                                            font.pixelSize: 11
                                            font.bold: true
                                            color: theme.colors.yellow || "#D97706"
                                            elide: Text.ElideRight
                                        }

                                        SalvageButton {
                                            visible: !backend.decEditingRam
                                            enabled: !backend.busy && backend.hasAge
                                            text: qsTr("Edit")
                                            onClicked: backend.enterRamEditMode()
                                        }

                                        SalvageButton {
                                            visible: backend.decEditingRam
                                            enabled: !backend.busy && backend.hasAge
                                            text: qsTr("Save Changes")
                                            variant: "primary"
                                            onClicked: backend.saveEditedRamClicked()
                                        }

                                        SalvageButton {
                                            visible: backend.decEditingRam
                                            enabled: !backend.busy
                                            text: qsTr("Discard")
                                            onClicked: backend.discardRamEdits()
                                        }

                                        SalvageButton {
                                            text: qsTr("Clear Preview")
                                            variant: "danger"
                                            onClicked: backend.clearDecryptedPreview(true)
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 160
                                        radius: theme.radius
                                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.04)
                                        border.width: 1
                                        border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.16)

                                        ScrollView {
                                            anchors.fill: parent
                                            anchors.margins: 8
                                            clip: true
                                            TextArea {
                                                readOnly: !backend.decEditingRam
                                                selectByMouse: true
                                                wrapMode: TextArea.Wrap
                                                font.family: "monospace"
                                                font.pixelSize: 12
                                                color: theme.foreground
                                                background: Item {}
                                                text: backend.decPreviewText
                                                onTextChanged: if (backend.decEditingRam && text !== backend.decPreviewText) backend.decPreviewText = text
                                            }
                                        }
                                    }
                                }

                                Item { Layout.preferredHeight: 16 }
                            }
                        }
                    }

                    // PAGE 2: KEYCHAIN
                    Item {
                        ScrollView {
                            anchors.fill: parent
                            clip: true
                            contentWidth: availableWidth

                            ColumnLayout {
                                width: parent.width - 40
                                x: 20
                                y: 18
                                spacing: 12

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Label {
                                            Layout.fillWidth: true
                                            text: qsTr("Identity Keychain")
                                            font.pixelSize: 20
                                            font.bold: true
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: qsTr("Generates Post-Quantum Hybrid (ML-KEM-768 + X25519) keys by default.")
                                            font.pixelSize: 12
                                            wrapMode: Text.Wrap
                                            color: theme.colors.muted || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.7)
                                        }
                                    }

                                    Rectangle {
                                        Layout.preferredHeight: 24
                                        Layout.preferredWidth: permBadge.implicitWidth + 18
                                        radius: Math.min(4, theme.radius)
                                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.16)
                                        border.width: 1
                                        border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.4)
                                        Label {
                                            id: permBadge
                                            anchors.centerIn: parent
                                            text: "chmod 0600"
                                            font.family: "monospace"
                                            font.pixelSize: 11
                                            font.weight: Font.DemiBold
                                            color: theme.accent
                                        }
                                    }
                                }

                                // Generate Card
                                SalvageCard {
                                    Layout.fillWidth: true

                                    Label {
                                        Layout.fillWidth: true
                                        text: qsTr("Generate New Identity Keypair")
                                        font.pixelSize: 14
                                        font.bold: true
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        wrapMode: Text.Wrap
                                        font.pixelSize: 12
                                        color: theme.colors.muted || theme.foreground
                                        text: qsTr("Recommended: Protected Keypair saves a cleartext public key (for encrypting anytime) and a passphrase-encrypted private key into one folder — with zero plaintext private key left on disk.")
                                    }

                                    SalvageSegment {
                                        Layout.fillWidth: true
                                        items: [qsTr("Post-Quantum Hybrid (ML-KEM-768 + X25519)"), qsTr("Classic X25519 (Legacy)")]
                                        selectedIndex: backend.keyAlgorithmMode
                                        onSelectionChanged: function(idx) { backend.keyAlgorithmMode = idx }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        SalvageButton {
                                            variant: "primary"
                                            enabled: !backend.busy && backend.hasAge && backend.hasKeygen
                                            text: backend.keyAlgorithmMode === 0
                                                ? qsTr("Create Protected PQ Keypair…")
                                                : qsTr("Create Protected Classic Keypair…")
                                            onClicked: backend.createProtectedKeypairClicked()
                                        }

                                        SalvageButton {
                                            enabled: !backend.busy && backend.hasKeygen
                                            text: qsTr("Raw Key…")
                                            onClicked: backend.generateRawKeyClicked()
                                        }

                                        SalvageButton {
                                            visible: backend.canUseGeneratedInEncrypt
                                            text: qsTr("Use in Encrypt")
                                            onClicked: backend.useGeneratedKeyInEncrypt()
                                        }

                                        Item { Layout.fillWidth: true }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        visible: backend.generatedKeyInfo.length > 0
                                        wrapMode: Text.Wrap
                                        font.family: "monospace"
                                        font.pixelSize: 11
                                        color: backend.generatedKeyIsPQ
                                            ? (theme.colors.green || theme.accent)
                                            : (theme.colors.yellow || "#D97706")
                                        text: backend.generatedKeyInfo
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        SalvageField {
                                            Layout.fillWidth: true
                                            readOnly: true
                                            text: backend.generatedPubKey
                                            placeholderText: qsTr("Generated public key (age1pq1…) will appear here")
                                            font.family: "monospace"
                                            font.pixelSize: 12
                                        }

                                        SalvageButton {
                                            text: qsTr("Copy")
                                            enabled: backend.generatedPubKey.length > 0
                                            onClicked: backend.copyPublicKey(backend.generatedPubKey)
                                        }

                                        SalvageButton {
                                            text: qsTr("Save .txt…")
                                            enabled: backend.generatedPubKey.length > 0
                                            onClicked: backend.savePublicKeyClicked(backend.generatedPubKey)
                                        }
                                    }
                                }

                                // Inspect Card
                                SalvageCard {
                                    Layout.fillWidth: true

                                    Label {
                                        Layout.fillWidth: true
                                        text: qsTr("Inspect Existing Identity File")
                                        font.pixelSize: 14
                                        font.bold: true
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        wrapMode: Text.Wrap
                                        font.pixelSize: 12
                                        color: theme.colors.muted || theme.foreground
                                        text: qsTr("Derive the public recipient key and detect whether an identity file uses Post-Quantum ML-KEM-768 + X25519 or Legacy X25519.")
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        SalvageButton {
                                            enabled: !backend.busy && backend.hasKeygen
                                            text: qsTr("Choose Key File…")
                                            onClicked: backend.inspectKeyClicked()
                                        }

                                        SalvageButton {
                                            visible: !backend.hasKeygen
                                            text: qsTr("Locate age-keygen…")
                                            onClicked: backend.locateKeygen()
                                        }

                                        Item { Layout.fillWidth: true }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        visible: backend.inspectedKeyInfo.length > 0
                                        wrapMode: Text.Wrap
                                        font.family: "monospace"
                                        font.pixelSize: 11
                                        color: backend.inspectedKeyIsPQ
                                            ? (theme.colors.green || theme.accent)
                                            : (theme.colors.yellow || "#D97706")
                                        text: backend.inspectedKeyInfo
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        SalvageField {
                                            Layout.fillWidth: true
                                            readOnly: true
                                            text: backend.inspectedPubKey
                                            placeholderText: qsTr("Derived public key (age1pq1… / age1…) will appear here")
                                            font.family: "monospace"
                                            font.pixelSize: 12
                                        }

                                        SalvageButton {
                                            text: qsTr("Copy")
                                            enabled: backend.inspectedPubKey.length > 0
                                            onClicked: backend.copyPublicKey(backend.inspectedPubKey)
                                        }

                                        SalvageButton {
                                            text: qsTr("Save .txt…")
                                            enabled: backend.inspectedPubKey.length > 0
                                            onClicked: backend.savePublicKeyClicked(backend.inspectedPubKey)
                                        }
                                    }
                                }

                                Item { Layout.preferredHeight: 16 }
                            }
                        }
                    }
                }

                // Bottom Status Banner
                Rectangle {
                    id: bannerRect
                    Layout.fillWidth: true
                    Layout.margins: 12
                    Layout.topMargin: 4
                    visible: backend.bannerMessage.length > 0 || backend.busy
                    implicitHeight: bannerRow.implicitHeight + 16
                    radius: theme.radius

                    readonly property color bannerColor: {
                        if (backend.bannerKind === "error") return theme.colors.red || "#DC2626"
                        if (backend.bannerKind === "success") return theme.colors.green || theme.accent
                        return theme.accent
                    }

                    color: Qt.rgba(bannerColor.r, bannerColor.g, bannerColor.b, 0.14)
                    border.width: 1
                    border.color: Qt.rgba(bannerColor.r, bannerColor.g, bannerColor.b, 0.45)

                    RowLayout {
                        id: bannerRow
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 10

                        BusyIndicator {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 18
                            running: backend.busy
                            visible: backend.busy
                        }

                        Label {
                            objectName: "bannerLabel"
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            color: bannerRect.bannerColor
                            text: backend.bannerMessage
                        }
                    }
                }
            }
        }
    }

    SalvageDialogs {
        id: dialogs
        rightToLeft: win.rightToLeft
    }
}
