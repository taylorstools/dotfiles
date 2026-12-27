import QtQuick
import Quickshell
import Quickshell.Io

// The desktop's file dialog (GNOME's, the one apps get from
// xdg-desktop-portal), for opening several files or saving one.
//
// Qt only asks the portal under its xdgdesktopportal platform theme; under
// the gtk3 theme this shell runs with, FileDialog is GTK's own file chooser.
// The portal theme would lose the shell its icons, colours and font, and
// every app launched from here would inherit it, so shell.qml next to this
// shows the dialog from a small process of its own.
Scope {
    id: root

    readonly property bool active: process.running

    // Plain paths; empty when cancelled.
    signal done(paths: var)

    function openFiles(title, folder) {
        start("open", title, folder, "", "");
    }

    // The dialog suggests name in folder, and asks before replacing a file.
    function saveFile(title, folder, name, filter) {
        start("save", title, folder, name, filter ?? "");
    }

    function start(mode, title, folder, name, filter) {
        if (process.running)
            return;
        process.environment = {
            QT_QPA_PLATFORMTHEME: "xdgdesktopportal",
            PICK_MODE: mode,
            PICK_TITLE: title,
            PICK_FOLDER: toUrl(folder),
            PICK_FILE: name ? toUrl(folder + "/" + name) : "",
            PICK_FILTER: filter
        };
        process.running = true;
    }

    function toUrl(path) {
        return "file://" + path.split("/").map(encodeURIComponent).join("/");
    }

    Process {
        id: process
        command: ["qs", "--no-color", "-p", Quickshell.shellDir + "/FilePicker"]
        stdout: StdioCollector {
            id: output
        }
        onExited: root.done(output.text.split("\n").map(line => line.match(/PICKED file:\/\/(.*)$/)?.[1]).filter(path => path).map(decodeURIComponent))
    }
}
