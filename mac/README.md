# SnipBoard for macOS

Needs macOS 14 or later. The AI button also needs an Apple silicon Mac running macOS 26 or later with Apple Intelligence turned on.

## Build

Install Apple's command line tools (`xcode-select --install`) or Xcode, then run this in this folder:

```bash
./make-app.sh
```

It makes `dist/SnipBoard.app` and an installer disk image. The build is signed ad hoc, so macOS may ask for permissions again after each rebuild. To avoid that, sign with a certificate from your keychain:

```bash
SIGN_ID="Your Certificate Name" ./make-app.sh
```

## First run

macOS asks for **Screen Recording** permission the first time you snip. Turn SnipBoard on in System Settings › Privacy & Security, then reopen it. Pasting into other apps needs **Accessibility** permission.

## Check

```bash
.build/release/SnipBoard --clipboard-selftest
```
