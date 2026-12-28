# Changes

The Mac and Linux versions have their own version numbers. Every change published here gets a new one.

## Mac 2.3.3 (2026-12-27)

- **Launch links have clearer error messages**, such as "The link doesn't say which snipping area to use.", and a delay of up to 60 seconds (was 30). The snipping area in a `clippingMode` link can be written in any letter case.
- **Copying waits a little differently** when another app is holding the clipboard: up to 5 tries, 50 ms apart.
- **Tidier code comments.** Nothing else you see or use has changed.

## Linux 0.10.3 (2026-12-24)

- **Installs on Kali and on Debian testing and unstable.** ONNX Runtime, which runs the text reader, is now part of the package, so SnipBoard no longer needs one particular version from the system. The download is about 9 MB larger.
- **The text reader always uses that copy**, with Microsoft's usage reports switched off. If its files are damaged or missing, Text Extractor says so instead of letting Tesseract guess. Tesseract still reads the languages the main reader doesn't know.
- **The editor works with newer versions of Qt.** On those systems, marked-up snips were copied without the markings, and Save as and Scan text failed.

## Linux 0.10.2 (2026-12-23)

- **Downloading the built-in model works again.** The window that asks where to store it now opens in SnipBoard's own models folder, and Choose works there straight away. In KDE it opened in the home folder instead, because the models folder is inside a hidden one; elsewhere its Open button stayed grey.
- **The folder for screenshots** is picked in the same way.
- **Models and settings stay yours.** A downloaded model stays in use even if a later version offers a newer file for it, and a settings file that can't be read is kept beside the new one instead of being replaced. Upgrading, reinstalling, removing and installing again are now all tested with models in place.

## Mac 2.3.2 (2026-12-23)

- **Quit stays in the Dock's menu** when SnipBoard is kept in the Dock. While its window is closed, SnipBoard now still shows as running there, instead of looking closed and offering only Open.

## Mac 2.3.1 (not released on its own)

- **A friendlier Quit question,** with the icon, words and buttons centred.
- **"Draw a picture for this"** makes a picture of what the selected tile says. "Draw a lighthouse" still draws just a lighthouse.

## Mac 2.3.0 (not released on its own)

- **The AI box can change how text looks:** font, size, bold, italic, underline, strikethrough, colour, highlight, alignment, line spacing, lists, headings and links, on the whole text or on words you name. The tile shows the look, and pasting keeps it in apps that accept it. Plainly worded requests, such as "make it Georgia and bold", are carried out at once, without the model.
- **Pictures on a tile with text:** ask for "the last picture I copied", or for a new one. New pictures open Image Playground on Apple chips; on Intel Macs they come from an optional picture server you add in Settings › AI.
- **The AI box works on picture tiles:** ask about the text in a picture, translate it or turn it into a list.
- **Intel Macs:** the built-in model Qwen3.5 0.8B can look at pictures. If you already have it, press **Add Pictures** in its setup (116 MB).

## Mac 2.2.3 (not released on its own)

- **Move the capture bar:** drag the dots at its left end to see or capture what's behind it, also onto another display. Each capture starts with the bar at the top centre.
- **Quit from the Dock's or the menu bar icon's right-click menu really quits**, after asking. A quick ⌘Q still only hides SnipBoard, and holding ⌘Q quits without asking.
- **Permissions are in one place,** at the end of Settings: Screen Recording, Accessibility, Microphone and Login Items, each with its status and a button to System Settings. While something you use isn't allowed, the ⋯ menu and the menu bar icon's menu have a Permissions… link, and features that need it are greyed out with the reason on hover.
- When Screen Recording isn't allowed, the message says what to do if it already looks on in System Settings, and has a **Restart SnipBoard** button.
- The title bar shows the version while Settings is open.
- The menu bar icon is the right way up.
- "Open SnipBoard when you sign in" stays on when you update from a version before 2.2.2.
- **Install or update with one command in Terminal.** See the [Mac README](mac/README.md#installing-with-one-command).

## Linux 0.10.1 (2026-12-23)

- **"Draw a picture for this"** (also "draw this", "add a picture of this") makes a picture of what the tile says. This needs a picture server, or a larger model on a server for a simple line drawing. The start of the tile's text (up to 600 characters) is sent along only when you ask this way.
- **A clearer question before quitting:** Quit in the tray menu now shows the icon, the question and the two buttons centred, in fewer words.

## Linux 0.10.0 (not released on its own)

- **The AI box can change how text looks.** Ask for "make it Georgia and bold", "underline Saturday", "highlight the last line in yellow" or "turn it into a bulleted list", and the new tile shows the look. Pasting keeps it in apps that accept it, such as LibreOffice; apps for plain text, such as Kate, get the words.
- Plainly worded requests are carried out at once, without a model. Other requests need a model that supports tools; if it doesn't, only the words change and SnipBoard says so.
- **Pictures on tiles:** "add the last picture I copied" puts it under the text. "Add a picture of a lighthouse" makes a new one with a picture server: Settings > AI > Picture server takes any server with OpenAI's images/generations address. Without one, a larger model on a server can try a simple line drawing.
- **The AI box works on picture tiles:** the model gets the text SnipBoard reads from the picture. The built-in model Qwen3.5 0.8B can also look at the picture itself. If you downloaded it before, press Add Pictures in its setup (116 MB more).
- If a font you ask for isn't on your computer, SnipBoard uses a lookalike when it knows one and tells you; otherwise it leaves the font alone and says so.
- Opening the AI box selects your last request, so typing replaces it.

## Linux 0.9.7 (not released on its own)

- **Move the toolbar out of the way:** the snipping and Text Extractor toolbars have a dotted grip at their left end. Drag it to put the toolbar anywhere, also on another screen, and snip or read what was behind it. Each new capture starts with the toolbar back at the top centre.
- **Quit in the tray menu asks first**, because shortcuts stop working and nothing you copy is kept until SnipBoard is opened again. Signing out, shutting down and `snipboard --quit` never ask.
- While Settings is open, the window's title shows SnipBoard's version.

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
