import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root
    required property bool rightToLeft

    readonly property bool anyOpen:
        diceDialog.opened || recoveryDialog.opened || overwriteDialog.opened
        || weakPassDialog.opened || encIdDialog.opened || multiRecipDialog.opened
        || ramPassDialog.opened || ramMismatchDialog.opened || ramNewPassDialog.opened
        || protOverwriteDialog.opened || protPassDialog.opened || helpPopup.opened

    function openDiceDialog() { diceDialog.open() }
    function openRecoveryDialog() { recoveryDialog.open() }
    function toggleHelp() { helpPopup.opened ? helpPopup.close() : helpPopup.open() }
    function closeAll() {
        diceDialog.close()
        recoveryDialog.close()
        overwriteDialog.close()
        weakPassDialog.close()
        encIdDialog.close()
        multiRecipDialog.close()
        ramPassDialog.close()
        ramMismatchDialog.close()
        ramNewPassDialog.close()
        protOverwriteDialog.close()
        protPassDialog.close()
        helpPopup.close()
    }

    Connections {
        target: backend
        function onAskOverwrite(context, path) {
            overwriteDialog.context = context
            overwriteDialog.targetPath = path
            overwriteDialog.open()
        }
        function onAskWeakPassphrase(context, detail) {
            weakPassDialog.context = context
            weakPassDialog.detailText = detail
            weakPassDialog.open()
        }
        function onAskEncryptedIdentityPassphrase(context, filename, actionLabel) {
            encIdDialog.context = context
            encIdDialog.filename = filename
            encIdDialog.actionLabel = actionLabel
            encIdDialog.open()
        }
        function onAskMultiRecipientWarning(stanzaCount, filename) {
            multiRecipDialog.stanzaCount = stanzaCount
            multiRecipDialog.filename = filename
            multiRecipDialog.open()
        }
        function onAskReenterPassphraseForSave(filename) {
            ramPassDialog.filename = filename
            ramPassDialog.open()
        }
        function onAskPassphraseMismatchForSave(filename) {
            ramMismatchDialog.filename = filename
            ramMismatchDialog.open()
        }
        function onAskConfirmNewPassphraseForSave(filename, warningDetail) {
            ramNewPassDialog.filename = filename
            ramNewPassDialog.warningDetail = warningDetail
            ramNewPassDialog.open()
        }
        function onAskProtectedKeypairOverwrite(folderName, pubName, encKeyName) {
            protOverwriteDialog.folderName = folderName
            protOverwriteDialog.pubName = pubName
            protOverwriteDialog.encKeyName = encKeyName
            protOverwriteDialog.open()
        }
        function onAskProtectedKeypairPassphrase(encKeyName) {
            protPassDialog.encKeyName = encKeyName
            protPassDialog.open()
        }
    }

    // 1. Physical Dice-Roll BIP-39 Dialog
    Dialog {
        id: diceDialog
        objectName: "diceDialog"
        anchors.centerIn: Overlay.overlay
        width: 500
        modal: true
        focus: true
        title: qsTr("Generate 24-Word BIP-39 from Dice")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        property var stats: ({ validRolls: 0, invalidCount: 0, estimatedBits: 0, minimumRolls: 99, ready: false })
        property var activeIfaces: []

        onOpened: {
            diceField.text = ""
            diceMixCheck.checked = true
            diceDisplayOnlyCheck.checked = true
            activeIfaces = backend.activeNetworkInterfaces()
            stats = backend.evaluateDiceRolls("")
            diceField.forceActiveFocus()
        }
        onClosed: diceField.text = ""

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 10
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font.pixelSize: 12
                text: qsTr("Roll a six-sided die at least 99 times and enter digits 1 to 6. Pure dice mode uses deterministic SHA-256(rolls); mixed mode hashes rolls with Linux getrandom().")
            }

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font.pixelSize: 11
                font.weight: Font.DemiBold
                color: diceDialog.activeIfaces.length === 0
                    ? (theme.colors.green || theme.accent)
                    : (theme.colors.yellow || "#D97706")
                text: diceDialog.activeIfaces.length === 0
                    ? qsTr("Offline: no active network interfaces detected.")
                    : qsTr("Network active (%1): disconnect before generating a high-value seed.").arg(diceDialog.activeIfaces.join(", "))
            }

            TextField {
                id: diceField
                Layout.fillWidth: true
                font.family: "monospace"
                font.pixelSize: 12
                placeholderText: qsTr("Enter 99+ digits 1 to 6 (spaces ignored)")
                Material.roundedScale: theme.radius
                onTextChanged: diceDialog.stats = backend.evaluateDiceRolls(text)
            }

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font.pixelSize: 11
                font.weight: Font.DemiBold
                color: {
                    if (diceDialog.stats.invalidCount > 0)
                        return theme.colors.red || "#DC2626"
                    if (diceDialog.stats.ready)
                        return theme.colors.green || theme.accent
                    return theme.colors.yellow || "#D97706"
                }
                text: {
                    if (diceDialog.stats.invalidCount > 0)
                        return qsTr("Invalid character detected. Use only digits 1 to 6.")
                    if (diceDialog.stats.ready)
                        return qsTr("%1 rolls (%2 bits) · Ready for 256-bit BIP-39").arg(diceDialog.stats.validRolls).arg(diceDialog.stats.estimatedBits)
                    return qsTr("%1 / %2 rolls (%3 bits) · Keep rolling").arg(diceDialog.stats.validRolls).arg(diceDialog.stats.minimumRolls).arg(diceDialog.stats.estimatedBits)
                }
            }

            CheckBox {
                id: diceMixCheck
                text: qsTr("Mix with OS CSPRNG (uncheck for pure deterministic dice)")
                checked: true
            }

            CheckBox {
                id: diceDisplayOnlyCheck
                text: qsTr("Display only (disable clipboard copy)")
                checked: true
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Cancel")
                    onClicked: diceDialog.close()
                }
                SalvageButton {
                    text: qsTr("Generate 24 Words")
                    variant: "primary"
                    enabled: diceDialog.stats.ready
                    onClicked: {
                        const raw = diceField.text
                        diceField.text = ""
                        backend.generateBip39FromDice(raw, diceMixCheck.checked, diceDisplayOnlyCheck.checked)
                        diceDialog.close()
                    }
                }
            }
        }
    }

    // 2. Offline Recovery Guide Dialog
    Dialog {
        id: recoveryDialog
        objectName: "recoveryDialog"
        anchors.centerIn: Overlay.overlay
        width: 620
        modal: true
        focus: true
        title: qsTr("Offline Recovery Guide")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 12
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 320
                radius: theme.radius
                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.04)
                border.width: 1
                border.color: theme.colors.selection || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.16)

                ScrollView {
                    anchors.fill: parent
                    anchors.margins: 8
                    clip: true

                    TextArea {
                        readOnly: true
                        selectByMouse: true
                        wrapMode: TextArea.NoWrap
                        font.family: "monospace"
                        font.pixelSize: 11
                        color: theme.foreground
                        background: Item {}
                        text: backend.recoveryGuideText
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                SalvageButton {
                    text: qsTr("Save Guide…")
                    onClicked: backend.saveRecoveryGuide()
                }
                SalvageButton {
                    text: qsTr("Copy Guide")
                    onClicked: backend.copyRecoveryGuide()
                }
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Close")
                    variant: "primary"
                    onClicked: recoveryDialog.close()
                }
            }
        }
    }

    // 3. Overwrite Confirmation Dialog
    Dialog {
        id: overwriteDialog
        anchors.centerIn: Overlay.overlay
        width: 460
        modal: true
        focus: true
        title: qsTr("Overwrite Existing File?")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        property string context: ""
        property string targetPath: ""

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 12
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: qsTr("'%1' already exists. Do you want to replace it?").arg(overwriteDialog.targetPath)
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Cancel")
                    onClicked: overwriteDialog.close()
                }
                SalvageButton {
                    text: qsTr("Overwrite")
                    variant: "danger"
                    onClicked: {
                        overwriteDialog.close()
                        if (overwriteDialog.context === "encrypt")
                            backend.confirmEncryptOverwrite()
                        else if (overwriteDialog.context === "decrypt")
                            backend.confirmDecryptOverwrite()
                    }
                }
            }
        }
    }

    // 4. Weak Passphrase Warning Dialog
    Dialog {
        id: weakPassDialog
        anchors.centerIn: Overlay.overlay
        width: 480
        modal: true
        focus: true
        title: qsTr("Weak Passphrase Warning")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        property string context: ""
        property string detailText: ""

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 12
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: weakPassDialog.detailText
            }

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font.pixelSize: 12
                color: theme.colors.muted || theme.foreground
                text: qsTr("A weak passphrase is the easiest part of an encrypted archive to attack offline.")
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                SalvageButton {
                    visible: weakPassDialog.context === "encrypt"
                    text: qsTr("Use 24-Word BIP-39")
                    variant: "primary"
                    onClicked: {
                        weakPassDialog.close()
                        backend.generateBip39()
                    }
                }
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Cancel")
                    onClicked: weakPassDialog.close()
                }
                SalvageButton {
                    text: qsTr("Use Anyway")
                    variant: "danger"
                    onClicked: {
                        weakPassDialog.close()
                        if (weakPassDialog.context === "encrypt")
                            backend.confirmEncryptWeakPassphrase()
                        else if (weakPassDialog.context === "protectedKey")
                            backend.submitProtectedKeypairPassphrase("", "", true)
                    }
                }
            }
        }
    }

    // 5. Unlock Encrypted Identity Passphrase Dialog
    Dialog {
        id: encIdDialog
        anchors.centerIn: Overlay.overlay
        width: 460
        modal: true
        focus: true
        title: qsTr("Unlock Encrypted Key File")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        property string context: ""
        property string filename: ""
        property string actionLabel: ""

        onOpened: { encIdPassField.text = ""; encIdPassField.forceActiveFocus() }
        onClosed: encIdPassField.text = ""

        function submit() {
            const p = encIdPassField.text
            encIdPassField.text = ""
            encIdDialog.close()
            if (encIdDialog.context === "encrypt")
                backend.submitEncryptIdentityPassphrase(p)
            else if (encIdDialog.context === "decrypt")
                backend.submitDecryptIdentityPassphrase(p)
            else if (encIdDialog.context === "ramEdit")
                backend.submitRamEditIdentityPassphrase(p)
        }

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 12
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: qsTr("'%1' is passphrase-encrypted. Enter its passphrase to %2 in memory — no plaintext key is written to disk.")
                    .arg(encIdDialog.filename).arg(encIdDialog.actionLabel)
            }

            TextField {
                id: encIdPassField
                Layout.fillWidth: true
                echoMode: TextInput.Password
                placeholderText: qsTr("Key file passphrase")
                Material.roundedScale: theme.radius
                onAccepted: encIdDialog.submit()
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Cancel")
                    onClicked: encIdDialog.close()
                }
                SalvageButton {
                    text: qsTr("Unlock")
                    variant: "primary"
                    onClicked: encIdDialog.submit()
                }
            }
        }
    }

    // 6. Multi-Recipient Warning Dialog
    Dialog {
        id: multiRecipDialog
        anchors.centerIn: Overlay.overlay
        width: 480
        modal: true
        focus: true
        title: qsTr("Multi-Recipient File Warning")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        property int stanzaCount: 2
        property string filename: ""

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 12
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: qsTr("'%1' was encrypted for %2 recipients. Re-encrypting with your identity key file will replace the recipient list with only your key.")
                    .arg(multiRecipDialog.filename).arg(multiRecipDialog.stanzaCount)
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Cancel")
                    onClicked: multiRecipDialog.close()
                }
                SalvageButton {
                    text: qsTr("Re-Encrypt with My Key")
                    variant: "danger"
                    onClicked: {
                        multiRecipDialog.close()
                        backend.confirmMultiRecipientReencrypt()
                    }
                }
            }
        }
    }

    // 7. Re-enter Passphrase for RAM Save Dialog
    Dialog {
        id: ramPassDialog
        anchors.centerIn: Overlay.overlay
        width: 460
        modal: true
        focus: true
        title: qsTr("Re-enter Passphrase to Save")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        property string filename: ""

        onOpened: { ramPassField.text = ""; ramPassField.forceActiveFocus() }
        onClosed: ramPassField.text = ""

        function submit() {
            const p = ramPassField.text
            ramPassField.text = ""
            ramPassDialog.close()
            backend.submitRamEditPassphrase(p)
        }

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 12
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: qsTr("SalvAge does not retain your passphrase in memory. Re-enter it to atomically re-encrypt '%1' in place.")
                    .arg(ramPassDialog.filename)
            }

            TextField {
                id: ramPassField
                Layout.fillWidth: true
                echoMode: TextInput.Password
                placeholderText: qsTr("Passphrase")
                Material.roundedScale: theme.radius
                onAccepted: ramPassDialog.submit()
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Cancel")
                    onClicked: ramPassDialog.close()
                }
                SalvageButton {
                    text: qsTr("Save and Re-Encrypt")
                    variant: "primary"
                    onClicked: ramPassDialog.submit()
                }
            }
        }
    }

    // 8. Passphrase Mismatch on RAM Save Dialog
    Dialog {
        id: ramMismatchDialog
        anchors.centerIn: Overlay.overlay
        width: 480
        modal: true
        focus: true
        title: qsTr("Passphrase Does Not Match Original")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        property string filename: ""

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 12
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: qsTr("The passphrase entered does not match the one used to unlock '%1'. Re-encrypting with a mistyped passphrase could lock you out.")
                    .arg(ramMismatchDialog.filename)
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                SalvageButton {
                    text: qsTr("Re-enter Passphrase")
                    variant: "primary"
                    onClicked: {
                        ramMismatchDialog.close()
                        ramPassDialog.filename = ramMismatchDialog.filename
                        ramPassDialog.open()
                    }
                }
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Use New Passphrase…")
                    onClicked: {
                        ramMismatchDialog.close()
                        backend.confirmNewRamEditPassphrase("")
                    }
                }
                SalvageButton {
                    text: qsTr("Cancel")
                    onClicked: ramMismatchDialog.close()
                }
            }
        }
    }

    // 9. Confirm New Passphrase for RAM Save Dialog
    Dialog {
        id: ramNewPassDialog
        anchors.centerIn: Overlay.overlay
        width: 460
        modal: true
        focus: true
        title: qsTr("Confirm New Passphrase")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        property string filename: ""
        property string warningDetail: ""

        onOpened: { ramNewConfirmField.text = ""; ramNewConfirmField.forceActiveFocus() }
        onClosed: ramNewConfirmField.text = ""

        function submit() {
            const p = ramNewConfirmField.text
            ramNewConfirmField.text = ""
            ramNewPassDialog.close()
            backend.confirmNewRamEditPassphrase(p)
        }

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 12
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: qsTr("Type your new passphrase a second time to re-encrypt '%1'.").arg(ramNewPassDialog.filename)
            }

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                visible: ramNewPassDialog.warningDetail.length > 0
                color: theme.colors.yellow || "#D97706"
                font.pixelSize: 12
                text: ramNewPassDialog.warningDetail
            }

            TextField {
                id: ramNewConfirmField
                Layout.fillWidth: true
                echoMode: TextInput.Password
                placeholderText: qsTr("Confirm new passphrase")
                Material.roundedScale: theme.radius
                onAccepted: ramNewPassDialog.submit()
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Cancel")
                    onClicked: ramNewPassDialog.close()
                }
                SalvageButton {
                    text: qsTr("Confirm and Save")
                    variant: "primary"
                    onClicked: ramNewPassDialog.submit()
                }
            }
        }
    }

    // 10. Protected Keypair Overwrite Confirmation
    Dialog {
        id: protOverwriteDialog
        anchors.centerIn: Overlay.overlay
        width: 480
        modal: true
        focus: true
        title: qsTr("Overwrite Existing Keys in Folder?")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        property string folderName: ""
        property string pubName: ""
        property string encKeyName: ""

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 12
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: qsTr("'%1' or '%2' already exists in '%3'. Make sure you do not still need them to decrypt older archives.")
                    .arg(protOverwriteDialog.pubName).arg(protOverwriteDialog.encKeyName).arg(protOverwriteDialog.folderName)
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Cancel")
                    onClicked: protOverwriteDialog.close()
                }
                SalvageButton {
                    text: qsTr("Overwrite")
                    variant: "danger"
                    onClicked: {
                        protOverwriteDialog.close()
                        backend.confirmProtectedKeypairOverwrite()
                    }
                }
            }
        }
    }

    // 11. Protected Keypair Passphrase Dialog
    Dialog {
        id: protPassDialog
        anchors.centerIn: Overlay.overlay
        width: 460
        modal: true
        focus: true
        title: qsTr("Protect Private Key with a Passphrase")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        property string encKeyName: ""

        onOpened: {
            protPassField.text = ""
            protConfirmField.text = ""
            protPassField.forceActiveFocus()
        }
        onClosed: {
            protPassField.text = ""
            protConfirmField.text = ""
        }

        function submit() {
            const p = protPassField.text
            const c = protConfirmField.text
            protPassField.text = ""
            protConfirmField.text = ""
            protPassDialog.close()
            backend.submitProtectedKeypairPassphrase(p, c, false)
        }

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 10
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: qsTr("Choose a strong passphrase to encrypt '%1'. Your public key is saved alongside it in cleartext.")
                    .arg(protPassDialog.encKeyName)
            }

            TextField {
                id: protPassField
                Layout.fillWidth: true
                echoMode: TextInput.Password
                placeholderText: qsTr("Passphrase")
                Material.roundedScale: theme.radius
            }

            TextField {
                id: protConfirmField
                Layout.fillWidth: true
                echoMode: TextInput.Password
                placeholderText: qsTr("Confirm passphrase")
                Material.roundedScale: theme.radius
                onAccepted: protPassDialog.submit()
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                SalvageButton {
                    text: qsTr("Cancel")
                    onClicked: protPassDialog.close()
                }
                SalvageButton {
                    text: qsTr("Create Protected Keypair")
                    variant: "primary"
                    onClicked: protPassDialog.submit()
                }
            }
        }
    }

    // 12. Keyboard Shortcuts Overlay
    Popup {
        id: helpPopup
        objectName: "help"
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 24
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
            radius: theme.radius
        }

        ColumnLayout {
            spacing: 10
            LayoutMirroring.enabled: root.rightToLeft
            LayoutMirroring.childrenInherit: true

            Label {
                text: qsTr("Keyboard Shortcuts")
                font.pixelSize: 16
                font.bold: true
            }

            Repeater {
                model: [
                    { keys: "Ctrl+1 / 1", action: qsTr("Encrypt view") },
                    { keys: "Ctrl+2 / 2", action: qsTr("Decrypt view") },
                    { keys: "Ctrl+3 / 3", action: qsTr("Keychain view") },
                    { keys: "Ctrl+Shift+K", action: qsTr("Wipe all RAM buffers and clipboard") },
                    { keys: "F1 / ?", action: qsTr("Show or hide the shortcuts") },
                    { keys: "Ctrl+Q / Q", action: qsTr("Quit SalvAge") }
                ]
                delegate: RowLayout {
                    required property var modelData
                    spacing: 24

                    Label {
                        Layout.preferredWidth: 110
                        text: modelData.keys
                        color: theme.accent
                        font.family: "monospace"
                        font.bold: true
                    }
                    Label { text: modelData.action }
                }
            }
        }
    }
}
