import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root
    property string sectionTitle: ""
    property string badgeTitle: ""
    property int safety: 2 // 0 = PostQuantum, 1 = LegacyNonPQ, 2 = Unknown
    property string wrappingDetail: ""
    property string payloadDetail: ""
    property string encodingDetail: ""

    readonly property color toneColor: {
        if (safety === 0)
            return theme.colors.green || theme.accent
        if (safety === 1)
            return theme.colors.yellow || "#D97706"
        return theme.colors.muted || theme.foreground
    }

    implicitHeight: contentCol.implicitHeight + 20
    radius: theme.radius
    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.04)
    border.width: 1
    border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.14)

    ColumnLayout {
        id: contentCol
        anchors.fill: parent
        anchors.margins: 10
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Label {
                Layout.fillWidth: true
                text: root.sectionTitle
                font.pixelSize: 10
                font.bold: true
                color: theme.colors.muted || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.65)
                elide: Text.ElideRight
            }

            Rectangle {
                Layout.preferredHeight: 22
                Layout.preferredWidth: badgeLbl.implicitWidth + 16
                radius: Math.min(4, theme.radius)
                color: Qt.rgba(root.toneColor.r, root.toneColor.g, root.toneColor.b, 0.16)
                border.width: 1
                border.color: Qt.rgba(root.toneColor.r, root.toneColor.g, root.toneColor.b, 0.45)

                Label {
                    id: badgeLbl
                    anchors.centerIn: parent
                    text: root.badgeTitle
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: root.toneColor
                }
            }
        }

        Label {
            Layout.fillWidth: true
            text: root.wrappingDetail
            font.family: "monospace"
            font.pixelSize: 11
            wrapMode: Text.Wrap
            color: theme.foreground
        }

        Label {
            Layout.fillWidth: true
            text: root.payloadDetail + "  ·  " + root.encodingDetail
            font.family: "monospace"
            font.pixelSize: 10
            wrapMode: Text.Wrap
            color: theme.colors.muted || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.7)
        }
    }
}
