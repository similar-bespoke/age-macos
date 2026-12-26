import QtQuick
import QtQuick.Layouts

Rectangle {
    id: root
    default property alias content: innerCol.data
    property color customBorderColor: "transparent"
    property int cardPadding: 14
    property int cardSpacing: 10

    implicitHeight: innerCol.implicitHeight + cardPadding * 2
    radius: theme.radius
    color: theme.colors.lighter_background || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.04)
    border.width: 1
    border.color: customBorderColor.a > 0
        ? customBorderColor
        : (theme.colors.selection || Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.14))

    ColumnLayout {
        id: innerCol
        anchors.fill: parent
        anchors.margins: root.cardPadding
        spacing: root.cardSpacing
    }
}
