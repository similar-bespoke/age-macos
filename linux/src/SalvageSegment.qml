import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root
    property var items: []
    property int selectedIndex: 0
    signal selectionChanged(int index)

    implicitHeight: 36
    radius: theme.radius
    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07)
    border.width: 1
    border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.12)

    RowLayout {
        anchors.fill: parent
        anchors.margins: 3
        spacing: 3

        Repeater {
            model: root.items
            delegate: Rectangle {
                required property int index
                required property string modelData
                readonly property bool active: root.selectedIndex === index

                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Math.max(0, Math.min(theme.radius, 6))
                color: active ? theme.accent : (segMouse.containsMouse ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.06) : "transparent")

                Label {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    text: modelData
                    font.pixelSize: 12
                    font.weight: active ? Font.DemiBold : Font.Medium
                    color: active ? theme.accentForeground : theme.foreground
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                }

                MouseArea {
                    id: segMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.selectedIndex !== index) {
                            root.selectedIndex = index
                            root.selectionChanged(index)
                        }
                    }
                }
            }
        }
    }
}
