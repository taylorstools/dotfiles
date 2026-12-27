//@ pragma UseQApplication

// One file dialog in a process of its own, started by FilePicker.qml (see
// there for why). Prints "PICKED <url>" per chosen file and quits.
import QtQuick
import QtQuick.Dialogs
import Quickshell

ShellRoot {
    FileDialog {
        id: dialog
        title: Quickshell.env("PICK_TITLE") || "Open"
        fileMode: Quickshell.env("PICK_MODE") === "save" ? FileDialog.SaveFile : FileDialog.OpenFiles
        nameFilters: Quickshell.env("PICK_FILTER") ? [Quickshell.env("PICK_FILTER")] : []
        onAccepted: {
            const urls = fileMode === FileDialog.SaveFile ? [selectedFile] : Array.from(selectedFiles);
            urls.forEach(url => console.log("PICKED " + url));
            Qt.quit();
        }
        onRejected: Qt.quit()
    }

    Component.onCompleted: {
        dialog.currentFolder = Quickshell.env("PICK_FOLDER");
        if (Quickshell.env("PICK_FILE"))
            dialog.selectedFile = Quickshell.env("PICK_FILE");
        // Not here directly: before the event loop runs, open() does nothing.
        Qt.callLater(dialog.open);
    }
}
