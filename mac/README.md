# SnipBoard for macOS

Needs macOS 14 or later, on a Mac with an Apple chip or an Intel processor. The AI button also needs an Apple chip and macOS 26 or later with Apple Intelligence turned on; on other Macs it's grayed out.

The Intel version is built from the same code, but it hasn't been tested on an Intel Mac yet.

## Build

Install Apple's command line tools (`xcode-select --install`) or Xcode, then run this in this folder:

```bash
./make-app.sh
```

It makes `dist/SnipBoard.app` and an installer disk image. The app runs on both Apple chip and Intel Macs; to build for one kind only, set `ARCHS="arm64"` or `ARCHS="x86_64"`. The build is signed ad hoc, so macOS may ask for permissions again after each rebuild. To avoid that, sign with a certificate from your keychain:

```bash
SIGN_ID="Your Certificate Name" ./make-app.sh
```

## Opening it the first time

SnipBoard isn't signed with an Apple Developer ID, so macOS blocks a copy that was downloaded or came from another Mac. If you trust it and want to allow it:

1. Drag SnipBoard to Applications and open it. macOS says it can't check the app. Close that message.
2. Open System Settings › Privacy & Security, scroll down to the message about SnipBoard, and click **Open Anyway**.
3. Confirm with your password or Touch ID. You only do this once for each version.

A copy you build yourself isn't blocked.

## Permissions

macOS asks for **Screen Recording** permission the first time you snip. Turn SnipBoard on in System Settings › Privacy & Security, then reopen it. Pasting into other apps needs **Accessibility** permission.

## Check

```bash
.build/release/SnipBoard --clipboard-selftest
```
