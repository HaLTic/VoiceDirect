<p align="center"><img src="app/Icon.png" width="96" height="96" alt=""></p>

<h1 align="center"><a href="https://github.com/HaLTic/VoiceDirect/releases/latest/download/VoiceDirect-Apple-Silicon.dmg">Download Here</a></h1>
<p align="center">Apple Silicon · macOS 13 or later · DMG</p>

# VoiceDirect — Discord Drover for macOS

**Unblock Discord voice chat in the UAE without a VPN.** VoiceDirect is an independent app for Apple Silicon Macs that works locally with the Discord desktop client. Results can vary by network.

VoiceDirect was **vibe coded** with ChatGPT and Codex.

The helper starts at login and keeps running when you close the window. Open VoiceDirect to check the latest voice connection event, pause the helper, or resume it.

**Credit to [@hdrover](https://github.com/hdrover)** for [Discord Drover](https://github.com/hdrover/discord-drover). VoiceDirect adapts Drover’s Direct mode approach to voice discovery for macOS.

**[Download VoiceDirect for Apple Silicon](https://github.com/HaLTic/VoiceDirect/releases/latest/download/VoiceDirect-Apple-Silicon.dmg)** · [Release notes and checksums](https://github.com/HaLTic/VoiceDirect/releases/latest)

## Install

You need an Apple Silicon Mac running macOS 13 or later, the Discord desktop app, and permission to install a network extension. The packaged app includes the helper and Redirector. You can install it without a compiler or Terminal.

1. Open **VoiceDirect-Apple-Silicon.dmg** and drag **VoiceDirect** onto the **Applications** folder in the window.
2. Eject the VoiceDirect disk image and open **VoiceDirect** from Applications.
3. Choose **Install**. If the helper is already running, VoiceDirect shows its status automatically.
4. Review the macOS prompts. Approve **Mitmproxy Redirector** only if you trust it. On macOS 15, look under **System Settings → General → Login Items & Extensions → Network Extensions**.
5. Open Discord and join a new voice channel. Check that both participants can hear each other.

VoiceDirect uses an ad hoc signature and has no Apple notarization. macOS may block a downloaded copy. You can review and build the source below. Keep macOS security protections enabled.

## What the status means

| Window message | What to check |
| --- | --- |
| Waiting for Discord | Open the desktop app. Browser calls are outside the helper’s scope. |
| Connecting to Redirector | Review extension approval and check for another active capture tool. |
| Ready for Discord | The helper sent its process filter. Join a new channel to test it. |
| Waiting for a reply | The helper recognized a discovery request. Check the event time and try a fresh connection. |
| Voice reply received | The voice server answered the last discovery request. Check two-way audio in Discord. |

**Pause** stops the login agent until you choose **Resume** or log in again. Pausing during a call can interrupt it. The status is a record of the last event and can outlast a call.

## Network access and privacy

The signed Mitmproxy Redirector extension has system-level network access. VoiceDirect selects the Discord desktop process and its helpers, including non-voice TCP and UDP traffic. The Rust helper checks each flow against the selected process IDs, forwards TCP bytes without TLS decryption, and handles voice discovery over a local UDP socket. The helper assumes a single destination per UDP flow.

VoiceDirect does not install a root certificate, modify the Discord app, or use a remote proxy. Its status file contains a timestamp and a short message. The helper does not log packet contents, audio, or Discord credentials. The OS and other apps can keep their own diagnostics. Use it only where permitted. Network compatibility varies.

## Build and test

Use an Apple Silicon Mac with Xcode or compatible Apple developer tools, Swift 6, a current stable Rust toolchain with Cargo, and Python 3. The first build fetches locked Rust dependencies, the pinned Redirector package, and two Python packages for the Finder layout in a project-local virtual environment.

```sh
git clone https://github.com/HaLTic/VoiceDirect.git
cd VoiceDirect
./scripts/build.sh
```

The build runs eight tests, verifies the dependency checksum and signatures, generates the icon and notices, and tests installation in a temporary folder. It reads the current helper status if installed. It leaves the active login agent and network settings alone. The build creates a compressed DMG, mounts it read-only, and verifies the app signature, file contents, Applications shortcut, and Finder layout before ejecting it.

The release files are `dist/VoiceDirect-Apple-Silicon.dmg` and `dist/SHA256SUMS`. To check a download, put both files in the same directory and run `shasum -a 256 -c SHA256SUMS` there.

| Source | Purpose |
| --- | --- |
| [app](app/) | SwiftUI window, setup, lifecycle controls, and icon generator |
| [agent/src](agent/src/) | Rust relay, IPC framing, Objective-C Discord process observer, and tests |
| [agent/Install.command](agent/Install.command) | Standalone helper installer for development, separate from the app build |
| [scripts](scripts/) | App packaging, integration checks, and third-party notices |

## Remove

Quit VoiceDirect, run [Uninstall.command](agent/Uninstall.command) from the extracted source tree with [common.sh](agent/common.sh) beside it, and move VoiceDirect.app to the Trash. The script removes the per-user login item and helper under `~/Library/Application Support/VoiceDirect`. If no other software uses Mitmproxy Redirector, disable its network extension and remove its app from Applications. Reopen Discord to reconnect.

## Credits

- **[Discord Drover](https://github.com/hdrover/discord-drover)** by [@hdrover](https://github.com/hdrover) provided the model for how VoiceDirect handles Discord’s initial UDP voice requests. Drover runs on Windows. VoiceDirect implements the technique in Rust on Apple Silicon.
- Local traffic forwarding uses [Mitmproxy Redirector](https://github.com/mitmproxy/mitmproxy_rs) from [mitmproxy-macos 0.12.16](https://pypi.org/project/mitmproxy-macos/0.12.16/). The app includes third-party notices in the VoiceDirect menu.

This independent project has no affiliation with Discord or mitmproxy.
