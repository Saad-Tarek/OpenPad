# OpenPad

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

**An AI agent that lives on your iPad and asks before it sends anything.**

OpenPad is a chat app with real tools behind it. You bring your own AI key; the agent then works
on the iPad itself, with a Linux shell, a web browser and your files, and can work in other apps
for you. Before it sends, buys, changes or deletes anything, it shows you a card and waits.

Status: works on the author's iPad Pro (iPadOS 27). It is not on the App Store or TestFlight yet,
so today you build it yourself with Xcode. It is early software: read "Limits" before trusting it.

## What it does

| | |
|---|---|
| **Chat with tools** | Ask in plain words. The agent writes and runs code, makes documents and PDFs, and fixes files, on the iPad. No server of yours is needed. |
| **A Linux shell on the device** | Alpine Linux runs inside the app, with its package manager, Python, and audio and video tools. |
| **A web browser the agent can use** | It reads pages, fills in forms and attaches files. |
| **Screen control from one app** | The agent can look at the screen, tap and type in other apps. Pairing is done inside the app with a six-digit code; no Mac is needed after the app is installed. Works upright and sideways. |
| **Approval cards** | Before the agent presses a button that sends, buys, changes or deletes, you see a card with the answers that were filled in, and tap Allow or Cancel. Only a tap inside the app counts. Giving a file to a website has its own card. |
| **The shell cannot go behind the card** | While the browser is working on a site, the Linux shell cannot connect to that site, by address or by name. A site where a card was shown stays closed to the shell until the app restarts. |
| **Battery health** | The agent can read the battery's real capacity and cycle count. |
| **Your key, your provider** | Works with the AI provider you choose. Nothing is sent to us. |

## Limits

- The locks stop shortcuts, not deliberate tricks. A program that hides where it is going (an
  outside relay, a tunnel) can still get past the shell block. Do not leave it alone with real
  applications or payments.
- The video tool refuses to send to ordinary web addresses, but streaming addresses (udp, rtp,
  rtsp) are not checked yet, and it can still read from any site. Both are being fixed.
- If the shell is sent through a proxy or a Tailscale node in Settings, the shell block is weaker
  on that path. This is being tested and fixed.
- The shell block covers every chat at once, and it can get in the way: for example a download
  from a site the browser has just opened is refused. Restarting the app clears it.
- Screen control reads words on the screen. Buttons that are only a picture are not understood yet.
- Screen control needs Developer Mode on the iPad and uses Apple's developer services. A build
  with it may not pass App Store review.
- Tested on one iPad so far. iPhone and Android are untested in this fork.

## Building

You need a Mac with Xcode, and Go 1.25 or newer. The parts that run Linux, audio and video are
built from source, not shipped as ready files. The full guide, with requirements and fixes for
common failures, is [BUILDING.md](BUILDING.md). The short version:

```sh
git clone --recurse-submodules https://github.com/Saad-Tarek/OpenPad.git
cd OpenPad

# order matters: the video library links against the audio one
./deps/build_lame.sh && ./deps/build_ffmpeg.sh
./deps/build_ish.sh && ./deps/prepare_alpine_rootfs.sh
./deps/build_rclone_ios.sh
./deps/build_idevice.sh
open src/ios/Minis.xcodeproj
```

The Apple team is left empty in the Xcode project: choose your own team in Signing & Capabilities
for every target, and change the bundle identifier `com.ipadagent.app` (and the matching app group
and iCloud names) to ones you own. Two third-party parts carry our changes as patches:

- `deps/idevice-patch/` is applied by `deps/build_idevice.sh`.
- `deps/ish-patch/` is applied by hand; see its README.

Some file and folder names inside the project still carry the name of the project this was
forked from. They are kept on purpose: renaming them would lose saved chats and keys on update.

## Licence

OpenPad is free software under [GPL-3.0](LICENSE). The screen control code in `deps/idevice-patch/`
and `src/ios/ScreenControl/Device/` comes from iphone-use-app and is AGPL-3.0. Every bundled
project, with its version and licence, is listed in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

OpenPad is not affiliated with Apple or with any project named below.

## Thanks

OpenPad is a modified version of [OpenMinis](https://github.com/OpenMinis/OpenMinis) (GPL-3.0).
The chat, the on-device Linux shell, the browser and the skills are their work, and OpenPad would
not exist without it. Thank you.

Thanks also to [iSH](https://github.com/ish-app/ish),
[idevice](https://github.com/jkcoxson/idevice),
[iphone-use-app](https://github.com/EliotAndres/iphone-use-app),
[iCTRL](https://github.com/OpenMinis/iCTRL),
[Skydive](https://github.com/JuanQuenga/skydive-ios), StosVPN and LocalDevVPN,
[Alpine Linux](https://alpinelinux.org), [FFmpeg](https://ffmpeg.org) and
[LAME](https://lame.sourceforge.io), whose work or ideas this builds on.
