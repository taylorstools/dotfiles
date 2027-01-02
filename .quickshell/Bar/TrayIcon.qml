import QtQuick
import Quickshell
import Quickshell.Widgets
import qs.Common

// One tray item: left click activates, right click opens the app's menu,
// middle click is the secondary action, scrolling scrolls. Used on the bar
// (tray not collapsed) and in the tray flyout. The menu is drawn by
// Bar/ContextMenu.qml; `activated` fires after a left-click activate.
Item {
    id: root

    required property var modelData
    // On the bar: the menu floats above the bar, not just above the icon.
    property bool onBar: false
    property real iconSize: 16

    signal activated

    width: iconSize + Theme.spacingS
    height: iconSize + Theme.spacingS

    Rectangle {
        anchors.fill: parent
        radius: Theme.cornerRadius / 2
        color: root.onBar ? Theme.barHighlight(false, mouse.containsMouse) : (mouse.containsMouse ? Theme.widgetHover : "transparent")
    }

    IconImage {
        anchors.centerIn: parent
        implicitSize: root.iconSize
        source: root.modelData.icon
        asynchronous: true
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onClicked: event => {
            const item = root.modelData;
            if (event.button === Qt.MiddleButton) {
                item.secondaryActivate();
            } else if (event.button === Qt.RightButton || item.onlyMenu) {
                const screen = root.QsWindow.window?.screen;
                if (item.hasMenu && screen) {
                    const p = root.mapToItem(null, root.width / 2, 0);
                    const y = root.onBar ? screen.height - Theme.barThickness : p.y;
                    Popouts.openTrayMenu(screen, p.x, y - Theme.spacingS, item.menu);
                }
            } else {
                item.activate();
                root.activated();
            }
        }
        onWheel: wheel => root.modelData.scroll(wheel.angleDelta.y / 120, false)
    }
}
