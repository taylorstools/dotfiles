import QtQuick
import qs.Common

// The box around a panel's text input (launcher, runner, clipboard, emoji
// picker, window switcher), matching the Polkit and settings fields: filled,
// with a border in primary while it takes typing and a faint grey otherwise.
// Put the icon and the TextInput inside.
Rectangle {
    property bool active: true

    height: 40
    radius: Theme.cornerRadius / 1.5
    color: Theme.surfaceContainerHigh
    border.width: 1
    border.color: active ? Theme.primary : Theme.withAlpha(Theme.outline, 0.5)
}
