import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

Button {
    id: root
    property string variant: "secondary" // "primary", "secondary", "danger"

    highlighted: variant === "primary"
    Material.roundedScale: theme.radius
    focusPolicy: Qt.NoFocus
    implicitHeight: variant === "primary" ? 38 : 34

    readonly property color dangerColor: theme.colors.red || "#DC2626"
    readonly property color borderColor: {
        if (variant === "primary")
            return "transparent"
        if (variant === "danger")
            return Qt.rgba(dangerColor.r, dangerColor.g, dangerColor.b, 0.45)
        return theme.colors.selection || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.2)
    }
    readonly property color fillColor: {
        if (variant === "primary")
            return root.down ? Qt.darker(theme.accent, 1.12) : (root.hovered ? Qt.lighter(theme.accent, 1.06) : theme.accent)
        if (variant === "danger")
            return Qt.rgba(dangerColor.r, dangerColor.g, dangerColor.b, root.hovered ? 0.22 : 0.12)
        return root.down
            ? (theme.colors.selection || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.16))
            : (root.hovered ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)
                            : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.05))
    }

    opacity: enabled ? 1.0 : 0.45

    background: Rectangle {
        radius: theme.radius
        color: root.fillColor
        border.width: root.variant === "primary" ? 0 : 1
        border.color: root.borderColor
    }

    contentItem: Label {
        text: root.text
        font.pixelSize: root.variant === "primary" ? 13 : 12
        font.weight: Font.DemiBold
        color: root.variant === "primary" ? theme.accentForeground
             : (root.variant === "danger" ? root.dangerColor : theme.foreground)
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        leftPadding: root.variant === "primary" ? 14 : 10
        rightPadding: root.variant === "primary" ? 14 : 10
        elide: Text.ElideRight
    }
}
