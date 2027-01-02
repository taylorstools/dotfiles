import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Widgets
import qs.Common
import qs.Services
import qs.Widgets

// Port of Taylor's old BetterRunningApps plugin, styled like Windows 11's
// taskbar: each app is as wide as its title needs, up to fullTitleWidth. As
// more windows open the longest titles shrink first (and fade out at the end)
// so the strip stays inside its budget, and below minTitleWidth the pills drop
// to icon-only.
//
// What changed from the plugin:
//  - Windows come straight from niri's IPC (Services/Niri.qml) instead of
//    a compositor service, ordered by layout (workspace, column, row).
//  - The bar passes the space it actually has free in allottedPrimarySize,
//    so the strip shrinks against the real layout, not just the settings.
//  - Settings live in Common/Settings.qml (Shell Settings > Taskbar) instead
//    of plugin_settings.json.
//  - Horizontal bar only (the vertical column layout was dropped).
Item {
    id: root

    property var parentScreen: null
    property real barThickness: Theme.barThickness
    property real widgetThickness: Theme.widgetThickness
    property var hoveredItem: null

    // Free space the bar can give this widget. <= 0 means "unknown".
    property real allottedPrimarySize: 0

    readonly property real horizontalPadding: 2   // with no pill background

    // Tunables (Shell Settings > Taskbar)
    readonly property real appIconSize: Theme.barIconSize(barThickness, Settings.runningAppsLargeIcons)
    readonly property bool groupByApp: Settings.runningAppsGroupByApp
    readonly property bool currentWorkspaceOnly: Settings.runningAppsCurrentWorkspaceOnly

    property real fullTitleWidth: Settings.runningAppsFullTitleWidth       // title area width when there is plenty of room
    property real minTitleWidth: Settings.runningAppsMinTitleWidth         // below this label width, pills drop to icon-only instead of a tiny slice
    property real maxRunningAppsWidth: Settings.runningAppsMaxWidth > 0 ? Settings.runningAppsMaxWidth : -1  // hard cap (px); <= 0 falls back to maxWidthFraction
    property real maxWidthFraction: (Number(Settings.runningAppsMaxWidthPercent) || 100) / 100  // fraction of the screen width running apps may occupy before shrinking
    property real reservedBarWidth: Settings.runningAppsReservedWidth      // additional px to subtract from the budget

    // Pills sit edge to edge like the bar's right-side widgets; this is the
    // space from a pill's edge to its icon, and after its title.
    readonly property real pillPadding: Theme.spacingS + Theme.barHighlightInsetX
    readonly property real titleGap: 6
    // How much of a cut-off title fades out.
    readonly property real titleFade: 14
    // The mark under each icon: the dock's round dot, or a short pill for the
    // focused app, both centred on the same line.
    readonly property real indicatorHeight: Theme.snap(3)
    readonly property real indicatorDot: Theme.snap(4)
    // The icon and title sit near the middle of the space above the mark:
    // centred exactly they looked a little high, so 1px lower (Taylor's call).
    readonly property real contentOffset: Theme.snap(-indicatorHeight / 2 + 1)
    // A pill is iconAreaWidth plus its title area. titleChrome is the part of
    // the title area that isn't text (2px of it slack for rounding).
    readonly property real iconAreaWidth: 24 + Theme.spacingXS
    readonly property real titleChrome: pillPadding * 2 + appIconSize + titleGap - iconAreaWidth + 2

    // Window data

    readonly property var sortedWindows: {
        const all = Niri.sortedWindows;
        if (!currentWorkspaceOnly)
            return all;
        const wsId = Niri.activeWorkspaceId(parentScreen ? parentScreen.name : "");
        return all.filter(w => w.workspace_id === wsId);
    }

    readonly property var groupedWindows: {
        if (!groupByApp)
            return [];
        const groups = new Map();
        for (const w of sortedWindows) {
            const appId = w.app_id || "unknown";
            if (!groups.has(appId))
                groups.set(appId, {
                    "appId": appId,
                    "windows": []
                });
            groups.get(appId).windows.push(w);
        }
        return Array.from(groups.values());
    }

    readonly property string focusedAppId: {
        const w = sortedWindows.find(win => win.is_focused);
        return w ? (w.app_id || "") : "";
    }

    readonly property int windowCount: groupByApp ? groupedWindows.length : sortedWindows.length

    // The Repeater is keyed by plain ids (window ids, or app ids when
    // grouped) so delegates survive title/focus changes; each delegate looks
    // its live data up by key.
    readonly property var modelKeys: groupByApp ? groupedWindows.map(g => g.appId) : sortedWindows.map(w => w.id)

    function groupFor(appId) {
        return groupedWindows.find(g => g.appId === appId) ?? null;
    }

    // Adaptive width

    readonly property real availableWidth: {
        if (maxRunningAppsWidth > 0)
            return maxRunningAppsWidth;
        const screenW = parentScreen ? parentScreen.width : 0;
        if (screenW <= 0)
            return -1; // unknown: don't shrink
        return screenW * maxWidthFraction - reservedBarWidth;
    }

    FontMetrics {
        id: titleMetrics
        font.family: Theme.fontFamily
        font.weight: Theme.fontWeight
        font.pixelSize: Theme.barTextSize(root.barThickness)
    }

    function titleOf(windowData) {
        return windowData?.title || "(Unnamed)";
    }

    // The title area each pill would like, by model key.
    readonly property var wantedTitleWidths: {
        // advanceWidth() is a plain call, so name the font here to measure
        // again when it changes.
        titleMetrics.font;
        const wanted = {};
        const add = (key, windowData) => {
            wanted[key] = Math.min(fullTitleWidth, Math.ceil(titleMetrics.advanceWidth(titleOf(windowData))) + titleChrome);
        };
        if (groupByApp)
            groupedWindows.forEach(g => add(g.appId, g.windows[0]));
        else
            sortedWindows.forEach(w => add(w.id, w));
        return wanted;
    }

    // The widest title area that keeps the strip inside the budget. Titles
    // shorter than it keep their own width and leave the rest to longer ones.
    function titleCapFor(budget) {
        if (windowCount === 0)
            return 0;
        if (budget <= 0)
            return fullTitleWidth;
        const widths = Object.values(wantedTitleWidths).sort((a, b) => a - b);
        let room = budget - horizontalPadding * 2 - widths.length * iconAreaWidth;
        for (let i = 0; i < widths.length; i++) {
            const share = room / (widths.length - i);
            if (widths[i] > share)
                return share;
            room -= widths[i];
        }
        return fullTitleWidth;
    }

    // The settings budget is a ceiling; the bar's allotment can only tighten it.
    readonly property real layoutBudget: {
        if (allottedPrimarySize <= 0)
            return availableWidth;
        return availableWidth > 0 ? Math.min(availableWidth, allottedPrimarySize) : allottedPrimarySize;
    }

    readonly property real titleCap: titleCapFor(layoutBudget)
    readonly property bool labelsVisible: windowCount > 0 && titleCap >= minTitleWidth
    // Icon-only pills, squeezed down to 24 when there are a great many.
    readonly property real iconOnlyWidth: {
        const room = layoutBudget > 0 && windowCount > 0 ? (layoutBudget - horizontalPadding * 2) / windowCount : 32;
        return floorToPixel(Math.max(24, Math.min(32, room)));
    }
    readonly property real calculatedSize: modelKeys.reduce((sum, key) => sum + pillWidth(key), horizontalPadding * 2)

    // Whole physical pixels, so every pill's edges are sharp.
    function floorToPixel(value) {
        return Math.floor(value * Theme.dpr + 0.001) / Theme.dpr;
    }

    function pillWidth(key) {
        if (!labelsVisible)
            return iconOnlyWidth;
        return floorToPixel(iconAreaWidth + Math.min(wantedTitleWidths[key] ?? 0, titleCap));
    }

    // Where the strip starts on the bar, to put the first pill on a whole
    // physical pixel: a fading title is drawn through a texture, which blurs
    // anywhere else.
    readonly property real stripX: (parent ? parent.x : 0) + x

    implicitWidth: windowCount > 0 ? calculatedSize : 0
    implicitHeight: barThickness
    width: implicitWidth
    height: implicitHeight
    visible: windowCount > 0

    // Scroll through windows, mouse wheel or touchpad.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton

        property real scrollAccumulator: 0
        readonly property real touchpadThreshold: 500

        function step(direction) {
            const windows = root.sortedWindows;
            if (windows.length < 2)
                return;
            const current = windows.findIndex(w => w.is_focused);
            let next;
            if (direction < 0)
                next = current === -1 ? 0 : Math.min(current + 1, windows.length - 1);
            else
                next = current === -1 ? windows.length - 1 : Math.max(current - 1, 0);
            Niri.focusWindow(windows[next].id);
        }

        onWheel: wheel => {
            const deltaY = wheel.angleDelta.y;
            const isMouseWheel = Math.abs(deltaY) >= 120 && (Math.abs(deltaY) % 120) === 0;
            if (isMouseWheel) {
                step(deltaY);
            } else {
                scrollAccumulator += deltaY;
                if (Math.abs(scrollAccumulator) >= touchpadThreshold) {
                    step(scrollAccumulator);
                    scrollAccumulator = 0;
                }
            }
            wheel.accepted = true;
        }
    }

    Row {
        anchors.left: parent.left
        anchors.leftMargin: Theme.snap(root.stripX + root.horizontalPadding) - root.stripX
        anchors.verticalCenter: parent.verticalCenter
        spacing: 0

        Repeater {
            model: root.modelKeys

            delegate: Item {
                id: delegateItem

                required property var modelData

                readonly property bool isGrouped: root.groupByApp
                readonly property var groupData: isGrouped ? root.groupFor(modelData) : null
                readonly property var windowData: isGrouped ? (groupData && groupData.windows.length > 0 ? groupData.windows[0] : null) : (Niri.windows[modelData] ?? null)
                readonly property string appId: isGrouped ? String(modelData) : (windowData ? (windowData.app_id || "") : "")
                readonly property bool isFocused: isGrouped ? (root.focusedAppId === appId) : (windowData ? windowData.is_focused : false)
                readonly property string windowTitle: root.titleOf(windowData)
                readonly property int groupCount: isGrouped && groupData ? groupData.windows.length : 1
                readonly property string appName: Apps.nameFor(appId)
                readonly property string tooltipText: {
                    if (isGrouped && groupCount > 1)
                        return appName + " (" + groupCount + " windows)";
                    return appName + (windowTitle ? " • " + windowTitle : "");
                }
                readonly property real visualWidth: root.pillWidth(modelData)

                implicitWidth: visualWidth
                width: visualWidth
                height: root.barThickness

                function activate() {
                    if (isGrouped && groupCount > 1) {
                        const wins = groupData.windows;
                        const current = wins.findIndex(w => w.is_focused);
                        Niri.focusWindow(wins[(current + 1) % wins.length].id);
                    } else if (windowData) {
                        Niri.focusWindow(windowData.id);
                    }
                }

                Item {
                    id: visualContent
                    anchors.fill: parent

                    Rectangle {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.barHighlightInsetX
                        anchors.rightMargin: Theme.barHighlightInsetX
                        anchors.topMargin: Theme.barHighlightInsetY
                        anchors.bottomMargin: Theme.barHighlightInsetY
                        radius: Theme.barHighlightRadius
                        color: Theme.barHighlight(delegateItem.isFocused, mouseArea.containsMouse)
                        border.width: delegateItem.isFocused ? 1 : 0
                        border.color: Theme.barHighlightBorder
                    }

                    Rectangle {
                        x: iconImg.x + (iconImg.width - width) / 2
                        y: parent.height - Theme.snap(4) - (root.indicatorHeight + height) / 2
                        width: delegateItem.isFocused ? Theme.snap(15) : root.indicatorDot
                        height: delegateItem.isFocused ? root.indicatorHeight : root.indicatorDot
                        radius: height / 2
                        color: delegateItem.isFocused ? Theme.primary : Theme.surfaceVariantText

                        Behavior on width {
                            NumberAnimation {
                                duration: Theme.animShort
                            }
                        }
                    }

                    IconImage {
                        id: iconImg
                        anchors.left: parent.left
                        anchors.leftMargin: root.labelsVisible ? root.pillPadding : Math.max(0, (delegateItem.visualWidth - width) / 2)
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: root.contentOffset
                        implicitSize: root.appIconSize
                        source: Apps.iconFor(delegateItem.appId)
                        asynchronous: true
                        visible: status === Image.Ready
                    }

                    MaterialIcon {
                        anchors.centerIn: iconImg
                        size: root.appIconSize
                        name: "sports_esports"
                        visible: !iconImg.visible && Apps.isSteamApp(delegateItem.appId)
                    }

                    // Initial-letter fallback, centred on the icon slot (not the
                    // whole pill, which would draw it over the title).
                    Text {
                        anchors.horizontalCenter: iconImg.horizontalCenter
                        anchors.verticalCenter: iconImg.verticalCenter
                        visible: !iconImg.visible && !Apps.isSteamApp(delegateItem.appId)
                        text: delegateItem.appId ? delegateItem.appName.charAt(0).toUpperCase() : "?"
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeight
                        font.pixelSize: 10
                        color: Theme.widgetText
                    }

                    // Window count, on the icon's top right corner, clear of
                    // the mark under it.
                    Rectangle {
                        anchors.right: iconImg.right
                        anchors.top: iconImg.top
                        anchors.rightMargin: -5
                        anchors.topMargin: -3
                        width: 14
                        height: 14
                        radius: 7
                        color: Theme.primary
                        visible: delegateItem.isGrouped && delegateItem.groupCount > 1
                        z: 10

                        StyledText {
                            anchors.centerIn: parent
                            text: delegateItem.groupCount > 9 ? "9+" : delegateItem.groupCount
                            font.pixelSize: 9
                            color: Theme.surface
                        }
                    }

                    // The title. One that doesn't fit fades out at the end
                    // instead of ending in "...".
                    Item {
                        id: titleBox

                        readonly property bool cutOff: title.implicitWidth > width

                        x: Theme.snap(root.pillPadding + root.appIconSize + root.titleGap)
                        width: Math.max(0, Theme.snap(delegateItem.visualWidth - x - root.pillPadding))
                        height: parent.height
                        visible: root.labelsVisible
                        clip: true

                        StyledText {
                            id: title
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.verticalCenterOffset: root.contentOffset
                            text: delegateItem.windowTitle
                            textFormat: Text.PlainText
                            font.pixelSize: Theme.barTextSize(root.barThickness)
                            maximumLineCount: 1
                        }

                        layer.enabled: cutOff && width > 0
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskSource: fadeMask
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1
                        }
                    }

                    Rectangle {
                        id: fadeMask
                        width: titleBox.width
                        height: titleBox.height
                        visible: false
                        layer.enabled: titleBox.layer.enabled
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop {
                                position: Math.max(0, 1 - root.titleFade / Math.max(1, titleBox.width))
                                color: "white"
                            }
                            GradientStop {
                                position: 1
                                color: "transparent"
                            }
                        }
                    }
                }

                MouseArea {
                    id: mouseArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    onClicked: mouse => {
                        if (mouse.button === Qt.LeftButton) {
                            delegateItem.activate();
                        } else if (mouse.button === Qt.RightButton) {
                            root.hoveredItem = null;
                            root.openMenu(delegateItem.windowData, delegateItem.mapToItem(null, delegateItem.width / 2, 0).x);
                        } else if (mouse.button === Qt.MiddleButton && delegateItem.windowData) {
                            Niri.closeWindow(delegateItem.windowData.id);
                        }
                    }
                    onEntered: root.hoveredItem = delegateItem
                    onExited: {
                        if (root.hoveredItem === delegateItem)
                            root.hoveredItem = null;
                    }
                }

                Tooltip {
                    target: delegateItem
                    text: delegateItem.tooltipText
                    shown: root.hoveredItem === delegateItem
                }
            }
        }
    }

    // Right-click menu above the bar, centred on the window's pill (`centerX`):
    // the app's launch rows, pin it to the dock, or close the window (the
    // plugin's menu only had Close).
    function openMenu(windowData, centerX) {
        const appId = DockApps.idForAppId(windowData?.app_id ?? "");
        const pinned = DockApps.isPinned(appId);
        const windowId = windowData?.id;
        Popouts.openContextMenuAboveBar(parentScreen, centerX, DockApps.launchRows(appId).concat([
            {
                icon: pinned ? "keep_off" : "keep",
                text: pinned ? "Unpin from dock" : "Pin to dock",
                action: () => DockApps.togglePin(appId)
            },
            {
                icon: "close",
                text: "Close",
                action: () => {
                    if (windowId !== undefined)
                        Niri.closeWindow(windowId);
                }
            }
        ]));
    }
}
