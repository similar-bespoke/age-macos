import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Rectangle {
    id: root
    property string path: ""
    property string placeholder: ""
    property string buttonText: qsTr("Browse…")
    signal pathEdited(string newPath)
    signal fileDropped(string urlOrPath)
    signal browseClicked()

    implicitHeight: 54
    radius: theme.radius
    color: dropArea.containsDrag
        ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.14)
        : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.04)
    border.width: dropArea.containsDrag ? 2 : 1
    border.color: dropArea.containsDrag
        ? theme.accent
        : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.16)

    DropArea {
        id: dropArea
        anchors.fill: parent
        onDropped: function(drop) {
            if (drop.hasUrls && drop.urls.length > 0) {
                root.fileDropped(drop.urls[0].toString())
            } else if (drop.hasText) {
                root.fileDropped(drop.text)
            }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 10
        spacing: 10

        TextField {
            id: field
            Layout.fillWidth: true
            text: root.path
            placeholderText: root.placeholder
            font.family: "monospace"
            font.pixelSize: 12
            Material.roundedScale: theme.radius
            background: Item {}
            onTextEdited: root.pathEdited(text)
        }

        SalvageButton {
            text: root.buttonText
            variant: "secondary"
            onClicked: root.browseClicked()
        }
    }
}
