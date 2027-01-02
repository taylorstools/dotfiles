import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import qs.Common
import qs.Services
import qs.Widgets

// App search in niri's overview: a search bar above the workspaces whenever
// the overview is open, with one row of results under it once you type.
// Until then the overview keeps the keyboard and its own keys (arrows, Enter,
// Esc). Typing, or clicking the bar, moves the keyboard here:
//   arrows or Tab pick an app, Enter launches it, Esc or emptying the search
//   goes back to the plain overview. So does a click outside.
// Hidden while a centred panel (the launcher, clipboard...) is open.
Scope {
    id: root

    property string query: ""
    // The search has the keyboard.
    property bool active: false
    property int currentIndex: 0
    readonly property bool shown: Niri.overviewOpen && Popouts.centerPanel === ""
    readonly property bool searching: active && query.trim() !== ""
    readonly property var results: searching ? Apps.search(query).slice(0, Config.overviewSearchResults) : []

    function begin(text) {
        searchInput.text = text;
        active = true;
        searchInput.forceActiveFocus();
    }

    // Back to the plain overview.
    function reset() {
        active = false;
        searchInput.text = "";
        currentIndex = 0;
    }

    function step(delta) {
        const count = results.length;
        if (count > 0)
            currentIndex = (currentIndex + delta + count) % count;
    }

    function launch(entry) {
        if (!entry)
            return;
        reset();
        Apps.launch(entry);
        // So the new window is what you see, not the overview around it.
        Niri.action("CloseOverview");
    }

    // A key that reached the overview's window below. False if it isn't one to
    // start a search with.
    function overviewKey(event) {
        const text = event.text;
        const shortcut = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier);

        if (shortcut || text < " " || text === "\x7f")
            return active;
        // The search takes the keyboard a moment after it starts, so a fast
        // typist's next keys still land here.
        if (active)
            searchInput.insert(searchInput.cursorPosition, text);
        else if (text !== " ")
            begin(text);
        return active;
    }

    onShownChanged: {
        if (!shown)
            reset();
    }

    Connections {
        target: Niri
        function onOverviewOpenChanged() {
            // Super with a panel open swaps it for the overview. Ones opened
            // from the overview stay.
            if (Niri.overviewOpen)
                Popouts.closeAll();
        }
    }

    // Typing in niri's overview: the overview keeps the keyboard (and its own
    // keys) until something is typed, then niri focuses this invisible window
    // and sends it that key (focus-on-type-in-overview in rules.kdl). One per
    // screen, as niri looks on the active output. niri only leaves again when
    // the window stops asking for the keyboard, so it does once the search
    // has it, and for a moment after a key that doesn't start one. Always up,
    // so a letter typed right after the overview opens isn't lost.
    Variants {
        model: Quickshell.screens

        PanelWindow {
            required property var modelData

            screen: modelData
            anchors {
                top: true
                left: true
            }
            implicitWidth: 1
            implicitHeight: 1
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            mask: Region {}

            WlrLayershell.namespace: "qstest:overview-keys"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: ready ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

            readonly property bool ready: root.shown && !searchInput.Window.active && !letGo.running
            // Qt only gives a window's items the focus a moment after niri
            // does, and drops keys until then: the first letter typed. So
            // they get it in advance. That does nothing while another of the
            // shell's windows has the keyboard, so `ready` waits for the
            // search window to lose it (Window.active), not just its input.
            onReadyChanged: {
                if (ready) {
                    keyCatcher.Window.contentItem.forceActiveFocus();
                    keyCatcher.forceActiveFocus();
                }
            }

            // Long enough for niri to see both changes, not just the last.
            Timer {
                id: letGo
                interval: 50
            }

            Item {
                id: keyCatcher
                focus: true
                Keys.onPressed: event => {
                    event.accepted = true;
                    if (!root.overviewKey(event))
                        letGo.restart();
                }
            }
        }
    }

    // Keeps the window up until the closing animation is done.
    PanelMotion {
        id: motion
        shown: root.shown
    }

    PanelWindow {
        id: searchWindow

        visible: motion.mapped
        // The monitor niri has focused.
        screen: Array.from(Quickshell.screens).find(s => s.name === Niri.focusedOutput) ?? Quickshell.screens[0]
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        // Until you search, clicks beside the bar are the overview's.
        mask: Region {
            item: root.active ? clickOutside : panel
        }

        WlrLayershell.namespace: "qstest:overview-search"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: root.active ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible)
                applyBlur();
        }

        Item {
            // Follows the panel as it grows.
            Region {
                id: blurRegion
                x: panel.x
                y: panel.y
                width: panel.width
                height: panel.height
            }
        }

        // Re-apply when blur is switched in the settings window.
        Connections {
            target: Settings
            function onBlurChanged() {
                searchWindow.applyBlur();
            }
        }

        function applyBlur() {
            // Region.radius only exists in newer Quickshell builds.
            if ("radius" in blurRegion)
                blurRegion.radius = panel.radius;
            if (searchWindow.BackgroundEffect !== undefined)
                searchWindow.BackgroundEffect.blurRegion = Settings.blur && !Wallpaper.xrayBackdrop ? blurRegion : null;
        }

        MouseArea {
            id: clickOutside
            anchors.fill: parent
            enabled: root.active
            onClicked: root.reset()
        }

        Rectangle {
            id: panel

            readonly property real pad: Theme.spacingM
            readonly property real barHeight: 48
            readonly property real tileHeight: 112
            readonly property real openHeight: barHeight + tileHeight + pad
            // niri's overview zoom is 0.5 (the default), so a quarter of the
            // screen is free above the current workspace. Centred in there
            // with the results open, so they don't cover it.
            readonly property real freeHeight: searchWindow.height / 4

            // X-ray: the blurred wallpaper under the panel's colour.
            WallpaperBackdrop {
                id: backdrop
                window: searchWindow
                onActiveChanged: searchWindow.applyBlur()
            }

            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.max(Theme.spacingS, Math.round((freeHeight - openHeight) / 2))
            width: Config.overviewSearchWidth
            height: root.searching ? openHeight : barHeight
            radius: Theme.flyoutRadius
            color: backdrop.panelColor
            border.width: 1
            border.color: root.active ? Theme.primary : Theme.blurBorder
            opacity: motion.progress
            clip: true

            Behavior on height {
                NumberAnimation {
                    duration: Theme.animDuration
                    easing.type: Easing.OutCubic
                }
            }

            // Clicking the bar starts a search; this also swallows clicks
            // that would otherwise reach the click-outside area.
            MouseArea {
                anchors.fill: parent
                cursorShape: root.active ? Qt.ArrowCursor : Qt.IBeamCursor
                onClicked: {
                    if (!root.active)
                        root.begin("");
                }
            }

            Item {
                id: searchBar
                anchors.left: parent.left
                anchors.right: parent.right
                height: panel.barHeight

                MaterialIcon {
                    id: searchIcon
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.spacingL
                    anchors.verticalCenter: parent.verticalCenter
                    name: "search"
                    size: 18
                    color: Theme.surfaceVariantText
                }

                TextInput {
                    id: searchInput
                    anchors.left: searchIcon.right
                    anchors.leftMargin: 10
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.spacingL
                    anchors.verticalCenter: parent.verticalCenter
                    // Until it's active, the click goes to the bar.
                    enabled: root.active
                    color: Theme.surfaceText
                    selectionColor: Theme.primarySelected
                    selectedTextColor: Theme.surfaceText
                    font.family: Theme.fontFamily
                    font.weight: Theme.fontWeight
                    font.pixelSize: Theme.fontSizeMedium
                    clip: true
                    focus: true

                    onTextChanged: {
                        root.query = text;
                        root.currentIndex = 0;
                        if (text === "" && root.active)
                            root.reset();
                    }

                    Keys.onPressed: event => {
                        switch (event.key) {
                        case Qt.Key_Escape:
                            root.reset();
                            break;
                        case Qt.Key_Return:
                        case Qt.Key_Enter:
                            root.launch(root.results[root.currentIndex]);
                            break;
                        case Qt.Key_Right:
                        case Qt.Key_Down:
                        case Qt.Key_Tab:
                            root.step(1);
                            break;
                        case Qt.Key_Left:
                        case Qt.Key_Up:
                        case Qt.Key_Backtab:
                            root.step(-1);
                            break;
                        default:
                            return;
                        }
                        event.accepted = true;
                    }

                    StyledText {
                        anchors.fill: parent
                        visible: searchInput.text === ""
                        text: "Search apps"
                        color: Theme.withAlpha(Theme.surfaceText, 0.6)
                        font.pixelSize: Theme.fontSizeMedium
                    }
                }
            }

            Row {
                id: resultRow
                anchors.top: searchBar.bottom
                anchors.left: parent.left
                anchors.leftMargin: panel.pad
                spacing: Theme.spacingS
                visible: root.searching

                readonly property real tileWidth: (panel.width - panel.pad * 2 - spacing * (Config.overviewSearchResults - 1)) / Config.overviewSearchResults

                Repeater {
                    model: root.results

                    delegate: Rectangle {
                        id: tile

                        required property var modelData
                        required property int index
                        readonly property bool selected: index === root.currentIndex

                        width: resultRow.tileWidth
                        height: panel.tileHeight
                        radius: 8
                        color: selected ? Theme.withAlpha(Theme.primary, 0.18) : (tileMouse.containsMouse ? Theme.widgetHover : "transparent")

                        IconImage {
                            id: appIcon
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: Theme.spacingL
                            implicitSize: 52
                            source: Apps.resolveIcon(tile.modelData.icon)
                            asynchronous: true
                        }

                        MaterialIcon {
                            anchors.centerIn: appIcon
                            visible: appIcon.status !== Image.Ready
                            name: "apps"
                            size: 44
                            color: Theme.surfaceVariantText
                        }

                        StyledText {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.margins: Theme.spacingXS
                            anchors.top: appIcon.bottom
                            anchors.topMargin: Theme.spacingS
                            horizontalAlignment: Text.AlignHCenter
                            text: tile.modelData.name || ""
                            font.pixelSize: 13
                            color: tile.selected ? Theme.primary : Theme.surfaceText
                            elide: Text.ElideRight
                        }

                        MouseArea {
                            id: tileMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.launch(tile.modelData)
                        }
                    }
                }
            }

            StyledText {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: panel.barHeight / 2
                visible: root.searching && root.results.length === 0
                text: "No matching apps"
                color: Theme.withAlpha(Theme.surfaceText, 0.6)
            }
        }
    }
}
