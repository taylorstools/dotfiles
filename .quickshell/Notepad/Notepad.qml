import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Common
import qs.FilePicker
import qs.Services
import qs.Widgets

// Notepad that slides in from the right edge.
//   qs ipc -p <this folder> call notepad toggle      (or ./run.sh notepad)
// Text is written to disk shortly after you stop typing, for scratch tabs and
// opened files alike. Esc closes, Ctrl+S saves (a scratch tab asks where, in
// a file chooser), Ctrl+O opens files, Ctrl+N / Ctrl+W add and close tabs, Ctrl+Tab and
// Ctrl+Shift+Tab switch. Double-click a scratch tab to rename it, middle-click
// to close it. Opens on the monitor niri has focused. Hidden while niri's
// overview is open, and back when it closes.
Scope {
    id: root

    property bool shown: false
    // Stays true until the slide-out animation has finished.
    readonly property bool mapped: motion.mapped
    property bool expanded: false

    // What's on disk for the current tab, so we know when there's something to save.
    property string savedText: ""
    property bool loadingText: false
    readonly property bool dirty: editor.text !== savedText
    property string errorText: ""

    property int renamingIndex: -1

    // Hidden by the overview, to come back when it closes.
    property bool returning: false
    // Coming back without taking the keyboard: you may have just picked a
    // window or launched an app. niri gives it to a panel that asks for it as
    // it appears, so this one only starts asking a moment later.
    property bool quiet: false

    Timer {
        id: quietTimer
        interval: 200
        onTriggered: root.quiet = false
    }

    Connections {
        target: Niri
        function onOverviewOpenChanged() {
            if (Niri.overviewOpen) {
                if (root.shown) {
                    root.hide();
                    root.returning = true;
                    root.quiet = true;
                }
            } else if (root.returning) {
                root.show();
                quietTimer.restart();
            }
        }
    }

    function show() {
        // Asked for in the overview: leave that, and it shows once it's closed.
        if (Niri.overviewOpen) {
            returning = true;
            quiet = false;
            Niri.action("CloseOverview");
            return;
        }
        returning = false;
        if (!mapped) {
            const screens = Array.from(Quickshell.screens);
            const target = screens.find(s => s.name === Niri.focusedOutput) ?? screens[0];
            if (target)
                window.screen = target;
        }
        shown = true;
        editor.forceActiveFocus();
    }

    function hide() {
        returning = false;
        quiet = false;
        if (!shown)
            return;
        flush();
        rememberPosition();
        renamingIndex = -1;
        shown = false;
    }

    function toggle() {
        if (shown)
            hide();
        else
            show();
    }

    function flush() {
        saveTimer.stop();
        if (!NotepadStore.ready || loadingText || !dirty)
            return;
        savedText = editor.text;
        contentFile.setText(editor.text);
    }

    function rememberPosition() {
        if (NotepadStore.ready)
            NotepadStore.updateTab(NotepadStore.currentIndex, {
                cursorPosition: editor.cursorPosition,
                scrollPosition: flick.contentY
            });
    }

    function loadText(text) {
        loadingText = true;
        savedText = text;
        editor.text = text;
        loadingText = false;
        const tab = NotepadStore.currentTab;
        editor.cursorPosition = Math.min(tab?.cursorPosition ?? 0, editor.length);
        Qt.callLater(() => {
            flick.contentY = Math.max(0, Math.min(tab?.scrollPosition ?? 0, flick.contentHeight - flick.height));
        });
    }

    function switchTab(index) {
        flush();
        rememberPosition();
        NotepadStore.switchTo(index);
        editor.forceActiveFocus();
    }

    function cycleTab(step) {
        const count = NotepadStore.tabs.length;
        if (count > 1)
            switchTab((NotepadStore.currentIndex + step + count) % count);
    }

    function newTab() {
        flush();
        rememberPosition();
        NotepadStore.addTab();
        editor.forceActiveFocus();
    }

    function closeTab(index) {
        flush();
        NotepadStore.closeTab(index);
        editor.forceActiveFocus();
    }

    function finishRename(index, title) {
        if (renamingIndex !== index)
            return;
        renamingIndex = -1;
        const trimmed = title.trim();
        if (trimmed !== "")
            NotepadStore.updateTab(index, {
                title: trimmed
            });
        editor.forceActiveFocus();
    }

    // Scratch tabs need a path first; opened files are just written now.
    function save() {
        if (NotepadStore.currentTab?.isTemporary)
            pickFile("save");
        else
            flush();
    }

    // The file dialog is a normal window and the notepad sits on the layer
    // above windows, so the notepad slides away until it closes.
    function pickFile(kind) {
        if (picker.active)
            return;
        flush();
        rememberPosition();
        renamingIndex = -1;
        errorText = "";
        shown = false;
        picker.kind = kind;
        if (kind === "save") {
            const title = NotepadStore.currentTab?.title ?? "Untitled";
            const name = title.includes(".") ? title : title + ".txt";
            picker.saveFile("Save As", NotepadStore.home + "/Documents", name);
        } else {
            picker.openFiles("Open", NotepadStore.home);
        }
    }

    // The dialog asks before replacing a file.
    function pickDone(kind, paths) {
        show();
        if (paths.length === 0)
            return;
        if (kind === "open")
            paths.forEach(path => NotepadStore.openFile(path));
        else
            writeTo(paths[0]);
    }

    function writeTo(path) {
        const index = NotepadStore.currentIndex;
        const text = editor.text;
        const writer = writerComponent.createObject(root);
        writer.saved.connect(() => {
            writer.destroy();
            root.savedText = text;
            root.errorText = "";
            NotepadStore.saveTabAs(index, path);
        });
        writer.saveFailed.connect(() => {
            writer.destroy();
            root.errorText = "Couldn't write " + path;
        });
        writer.path = path;
        writer.setText(text);
    }

    IpcHandler {
        target: "notepad"

        function toggle(): void {
            root.toggle();
        }
        function open(): void {
            root.show();
        }
        function close(): void {
            root.hide();
        }
    }

    // The current tab's file. Switching tabs changes the path, which loads it.
    FileView {
        id: contentFile
        path: NotepadStore.ready ? NotepadStore.currentPath : ""
        blockWrites: true
        atomicWrites: true
        printErrors: false

        onLoaded: {
            const t = text();
            if (t !== editor.text)
                root.loadText(t);
            else
                root.savedText = t;
        }
        onLoadFailed: error => {
            root.loadText("");
            if (error !== FileViewError.FileNotFound)
                root.errorText = "Couldn't read " + path;
        }
        onSaved: root.errorText = ""
        onSaveFailed: root.errorText = "Couldn't write " + path
    }

    FilePicker {
        id: picker
        property string kind
        onDone: paths => root.pickDone(kind, paths)
    }

    Component {
        id: writerComponent
        FileView {
            preload: false
            blockWrites: true
            atomicWrites: true
            printErrors: false
        }
    }

    Timer {
        id: saveTimer
        interval: 800
        onTriggered: root.flush()
    }


    PanelMotion {
        id: motion
        shown: root.shown
    }

    PanelWindow {
        id: window

        visible: root.mapped
        anchors {
            top: true
            bottom: true
            right: true
        }
        // Attached (Settings.attachPanels): the full height between the top of
        // the screen and the taskbar, against the right edge.
        readonly property real edgeGap: Theme.attachPanels ? 0 : Config.notepadEdgeGap

        margins {
            top: edgeGap
            bottom: edgeGap
            right: edgeGap
        }
        implicitWidth: Math.min(root.expanded ? Config.notepadExpandedWidth : Config.notepadWidth, (screen?.width ?? 10000) - edgeGap * 2)
        // Float over windows instead of pushing them aside.
        exclusionMode: ExclusionMode.Normal
        exclusiveZone: 0
        color: "transparent"

        WlrLayershell.namespace: "qstest:notepad"
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.keyboardFocus: root.shown && !root.quiet ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible)
                applyBlur();
        }

        Item {
            Region {
                id: blurRegion
                x: panel.x
                y: panel.y
                width: panel.width
                height: panel.height
            }
        }

        // Re-apply when blur is switched in the settings window, or the panel
        // changes shape (attached panels have square corners).
        Connections {
            target: Settings
            function onBlurChanged() {
                window.applyBlur();
            }
            function onAttachPanelsChanged() {
                window.applyBlur();
            }
        }

        function applyBlur() {
            // Region.radius only exists in newer Quickshell builds.
            if ("radius" in blurRegion)
                blurRegion.radius = panel.radius;
            if (window.BackgroundEffect !== undefined)
                window.BackgroundEffect.blurRegion = Settings.blur && !Wallpaper.xrayBackdrop ? blurRegion : null;
        }

        Shortcut {
            sequences: ["Escape"]
            enabled: root.shown
            onActivated: {
                if (root.renamingIndex >= 0) {
                    root.renamingIndex = -1;
                    editor.forceActiveFocus();
                } else {
                    root.hide();
                }
            }
        }
        Shortcut {
            sequences: [StandardKey.Save]
            enabled: root.shown
            onActivated: root.save()
        }
        Shortcut {
            sequences: [StandardKey.Open]
            enabled: root.shown
            onActivated: root.pickFile("open")
        }
        Shortcut {
            sequences: ["Ctrl+N", "Ctrl+T"]
            enabled: root.shown
            onActivated: root.newTab()
        }
        Shortcut {
            sequences: ["Ctrl+W"]
            enabled: root.shown
            onActivated: root.closeTab(NotepadStore.currentIndex)
        }
        Shortcut {
            sequences: ["Ctrl+Tab", "Ctrl+PgDown"]
            enabled: root.shown
            onActivated: root.cycleTab(1)
        }
        Shortcut {
            sequences: ["Ctrl+Shift+Tab", "Ctrl+Backtab", "Ctrl+PgUp"]
            enabled: root.shown
            onActivated: root.cycleTab(-1)
        }

        Rectangle {
            id: panel

            // X-ray: the blurred wallpaper under the panel's colour.
            WallpaperBackdrop {
                id: backdrop
                window: window
                onActiveChanged: window.applyBlur()
            }

            width: parent.width
            height: parent.height
            // Slides in from the screen edge; Settings > Appearance sets the speed.
            x: (1 - motion.progress) * (width + window.edgeGap)
            radius: Theme.notepadRadius
            color: backdrop.panelColor
            border.width: Theme.attachPanels ? 0 : 1
            border.color: Theme.blurBorder

            // Attached, only the side facing the desktop has a border, and
            // only with Settings.attachedPanelBorder.
            PanelEdges {
                visible: Theme.attachPanels && Theme.edgePanelBorder
                leftEdge: true
            }


            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.spacingL
                spacing: Theme.spacingM

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: Theme.spacingXS

                    StyledText {
                        Layout.fillWidth: true
                        text: "Notepad"
                        font.pixelSize: Theme.fontSizeLarge
                    }

                    ButtonCard {
                        CardButton {
                            icon: root.expanded ? "unfold_less" : "unfold_more"
                            iconRotation: 90
                            onClicked: root.expanded = !root.expanded
                        }

                        CardButton {
                            icon: "close"
                            onClicked: root.hide()
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 40
                    spacing: Theme.spacingS

                    ListView {
                        id: tabList

                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        orientation: ListView.Horizontal
                        // Spacing, tab widths and title margins are snapped to
                        // physical pixels: at scale 1.875 a 4 or 12px step is a
                        // half pixel, and a title drawn half a pixel off blurs.
                        spacing: Theme.snap(Theme.spacingXS)
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        model: NotepadStore.tabs
                        currentIndex: NotepadStore.currentIndex

                        delegate: Rectangle {
                            id: tabItem

                            required property var modelData
                            required property int index
                            readonly property bool current: index === NotepadStore.currentIndex
                            readonly property bool renaming: root.renamingIndex === index

                            width: Theme.snap(Math.max(96, Math.min(240, (tabList.width - tabList.spacing * (tabList.count - 1)) / Math.max(1, tabList.count))))
                            height: tabList.height
                            radius: Theme.cornerRadius
                            // The same fill as the text below, so the open tab reads as part of it.
                            color: current ? Theme.surfaceContainerHigh : (tabMouse.containsMouse ? Theme.widgetHover : "transparent")
                            // Bordered like the other text fields while its name is typed.
                            border.width: renaming ? 1 : 0
                            border.color: Theme.primary

                            MouseArea {
                                id: tabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                onClicked: mouse => {
                                    if (mouse.button === Qt.MiddleButton)
                                        root.closeTab(tabItem.index);
                                    else
                                        root.switchTab(tabItem.index);
                                }
                                onDoubleClicked: mouse => {
                                    if (mouse.button === Qt.LeftButton && tabItem.modelData.isTemporary)
                                        root.renamingIndex = tabItem.index;
                                }
                            }

                            StyledText {
                                anchors.left: parent.left
                                anchors.right: closeTabButton.visible ? closeTabButton.left : parent.right
                                anchors.leftMargin: Theme.snap(Theme.spacingM)
                                anchors.rightMargin: closeTabButton.visible ? Theme.spacingXS : Theme.spacingM
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !tabItem.renaming
                                text: tabItem.modelData.title
                                color: tabItem.current ? Theme.surfaceText : Theme.surfaceVariantText
                                elide: Text.ElideRight
                            }

                            TextInput {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: Theme.snap(Theme.spacingM)
                                anchors.rightMargin: Theme.spacingM
                                anchors.verticalCenter: parent.verticalCenter
                                visible: tabItem.renaming
                                color: Theme.surfaceText
                                selectionColor: Theme.primarySelected
                                selectedTextColor: Theme.surfaceText
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeight
                                font.pixelSize: Theme.fontSizeMedium
                                clip: true

                                onVisibleChanged: {
                                    if (visible) {
                                        text = tabItem.modelData.title;
                                        selectAll();
                                        forceActiveFocus();
                                    }
                                }
                                onAccepted: root.finishRename(tabItem.index, text)
                                onActiveFocusChanged: {
                                    if (!activeFocus && tabItem.renaming)
                                        root.finishRename(tabItem.index, text);
                                }
                            }

                            IconButton {
                                id: closeTabButton
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.spacingXS
                                anchors.verticalCenter: parent.verticalCenter
                                implicitHeight: 28
                                iconSize: 16
                                icon: "close"
                                contentColor: Theme.surfaceVariantText
                                visible: !tabItem.renaming && (tabItem.current || tabMouse.containsMouse || hovered)
                                onClicked: root.closeTab(tabItem.index)
                            }
                        }
                    }

                    IconButton {
                        icon: "add"
                        onClicked: root.newTab()
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: Theme.cornerRadius
                    // A field like the rest: Settings > Appearance's overlay opacity.
                    color: Theme.surfaceContainerHigh

                    Flickable {
                        id: flick

                        anchors.fill: parent
                        anchors.margins: Theme.spacingL
                        contentWidth: width
                        contentHeight: editor.height
                        flickableDirection: Flickable.VerticalFlick
                        boundsBehavior: Flickable.StopAtBounds
                        clip: true

                        function ensureVisible(r) {
                            if (contentY >= r.y)
                                contentY = r.y;
                            else if (contentY + height <= r.y + r.height)
                                contentY = r.y + r.height - height;
                        }

                        TextEdit {
                            id: editor

                            width: flick.width
                            // Fill the box so a click anywhere below the text lands in it.
                            height: Math.max(contentHeight, flick.height)
                            color: Theme.surfaceText
                            selectionColor: Theme.primarySelected
                            selectedTextColor: Theme.surfaceText
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeight
                            font.pixelSize: Config.notepadFontSize
                            wrapMode: TextEdit.Wrap
                            selectByMouse: true
                            persistentSelection: true
                            textFormat: TextEdit.PlainText

                            onCursorRectangleChanged: flick.ensureVisible(cursorRectangle)
                            onTextChanged: {
                                if (!root.loadingText)
                                    saveTimer.restart();
                            }
                        }
                    }

                    StyledText {
                        anchors.left: flick.left
                        anchors.top: flick.top
                        visible: editor.text === ""
                        text: "Start typing…"
                        color: Theme.withAlpha(Theme.surfaceText, 0.4)
                        font.pixelSize: Config.notepadFontSize
                    }

                    // Scroll position, only when the text doesn't fit.
                    Rectangle {
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.spacingXS
                        y: flick.y + flick.visibleArea.yPosition * flick.height
                        width: 4
                        height: flick.visibleArea.heightRatio * flick.height
                        radius: 2
                        color: Theme.withAlpha(Theme.surfaceText, 0.3)
                        visible: flick.contentHeight > flick.height
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: Theme.spacingS

                    ButtonCard {
                        CardButton {
                            icon: "save"
                            text: "Save"
                            onClicked: root.save()
                        }

                        CardButton {
                            icon: "folder_open"
                            text: "Open"
                            onClicked: root.pickFile("open")
                        }

                        CardButton {
                            icon: "note_add"
                            text: "New"
                            onClicked: root.newTab()
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: Theme.spacingL

                    StyledText {
                        text: editor.length + " characters"
                        color: Theme.surfaceVariantText
                        font.pixelSize: Theme.fontSizeSmall
                    }

                    StyledText {
                        text: "Lines: " + editor.text.split("\n").length
                        color: Theme.surfaceVariantText
                        font.pixelSize: Theme.fontSizeSmall
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: root.errorText !== "" ? root.errorText : (root.dirty ? "Saving…" : "Auto saved")
                        color: root.errorText !== "" ? Theme.error : (root.dirty ? Theme.surfaceVariantText : Theme.primary)
                        font.pixelSize: Theme.fontSizeSmall
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }

    // Buttons as one group, like the control center's settings, lock and
    // power, filled like the text box.
    component ButtonCard: Rectangle {
        default property alias buttons: buttonRow.data

        implicitWidth: buttonRow.implicitWidth + 6
        implicitHeight: 38
        radius: 10
        color: Theme.surfaceContainerHigh

        Row {
            id: buttonRow
            anchors.centerIn: parent
            spacing: 4
        }
    }

    component CardButton: IconButton {
        implicitHeight: 32
        radius: 8
    }
}
