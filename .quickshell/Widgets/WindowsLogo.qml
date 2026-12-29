import QtQuick
import QtQuick.Window
import qs.Common

// Windows 11's logo, four squares: Material Symbols has no Windows logo, only
// a window with panes. As large as the MaterialIcons next to it at the same
// `size`; the item itself is only as big as the squares.
Grid {
    id: root

    property real size: Theme.iconSize
    property color color: Theme.widgetText

    // The window's own ratio: the screen's (Theme.dpr) can be the scale
    // rounded up. Whole screen pixels keep the squares alike.
    readonly property real dpr: Window.window?.devicePixelRatio ?? Theme.dpr

    columns: 2
    spacing: Theme.snap(size * 1.6 / 24, dpr)

    Repeater {
        model: 4

        delegate: Rectangle {
            width: Theme.snap(root.size * 7.7 / 24, root.dpr)
            height: width
            radius: root.size * 0.6 / 24
            color: root.color
        }
    }
}
