# Changes

The Mac and Linux versions have their own version numbers. Every change published here gets a new one.

## Linux 0.9.6 (2026-12-17)

- Test data and sample settings no longer contain personal names.
- The AI window test clicks the right button again.

## Mac 2.2.2 (2026-12-17)

- New app ID: `io.github.curatedcoding.snipboard`. Your settings are carried over the first time 2.2.2 starts. macOS treats it as a new app, so turn SnipBoard on again in System Settings › Privacy & Security under **Screen Recording** and **Accessibility**. If Login Items lists SnipBoard twice, remove the older entry.

## Linux 0.9.5 (2026-12-17)

- **Clipboard history inside the SnipBoard window:** its Clipboard history button now shows your history in the window, as on the Mac. Click a tile to choose it, double-click to paste it into the app you were using. Click the button again or press Esc to go back; a snip you were editing stays as it was. The floating clipboard is unchanged.
- **Settings is a page of the SnipBoard window**, with a back arrow, instead of a separate window. It goes back to where you opened it from, with the back arrow, Esc or the window's X: the start page, the snip you were editing, the clipboard page, or the floating clipboard. Opened from the tray menu with no window open, it closes the window.
- The screenshots folder and border options in Settings open and close with an arrow.
- Picture tiles have **Open in SnipBoard Editor** in their menu.
- Settings is light, like the rest of the SnipBoard window; the theme setting is for the floating clipboard.

(0.9.4 was not released on its own.)

## Mac 2.2.1 (2026-12-17)

- **Menu bar icon** with the same menu as the Linux tray icon: New snip, Text extractor, Clipboard history, Open SnipBoard, Settings and Quit SnipBoard.
- **Settings goes back to where you opened it from**, with the back arrow, Esc or the window's X: the start page, the snip you were editing, the clipboard page, or the floating clipboard.
- **New installs start with clipboard history on.** Installs that never turned it on keep it off.
- **Intel Macs:** Settings › AI › Help with AI models opens a help page about servers, API keys and thinking switches.
- Image Playground is greyed out on Macs that can't run it, and Emoji & Symbols until SnipBoard is allowed in Accessibility. Hovering says why.
- Without Accessibility, a chosen tile is copied for you to paste, and the message now has a button that opens the Accessibility settings.
- Screen Recording's "Open System Settings" button in Settings works when the permission is already on.

(2.2.0 was not released on its own.)

## Mac 2.1.0 (2026-12-16)

- **Scrolling capture:** choose Scrolling in the snipping bar, drag a box around the part that scrolls (or click a window), then scroll by hand or click Auto-scroll. SnipBoard joins the pictures as the page moves. Headers and side menus that stay put are kept once.
- While you drag a box, its sides snap to nearby edges. Hold Option to drag freely.
- Open file starts in the screenshots folder.
- Tall pictures open fitted to width in the editor.

## Mac 2.0.0 and Linux 0.9.3 (2026-12-14)

- First release on GitHub: separate Mac packages for Apple chips and Intel, and a Debian package.
