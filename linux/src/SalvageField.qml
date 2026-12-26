import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

TextField {
    id: root
    implicitHeight: 40
    leftPadding: 12
    rightPadding: 12
    topPadding: 8
    bottomPadding: 8
    verticalAlignment: TextInput.AlignVCenter
    selectByMouse: true
    color: theme.foreground
    placeholderTextColor: theme.colors.muted || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.55)
    Material.roundedScale: theme.radius

    background: Rectangle {
        radius: theme.radius
        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.04)
        border.width: root.activeFocus ? 2 : 1
        border.color: root.activeFocus
            ? theme.accent
            : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.18)
    }
}
