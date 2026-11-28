<p align="center">
  <img src="docs/icon.png" alt="Dr. Mac icon: a smiling classic Mac wearing a doctor's head mirror and stethoscope" width="128" height="128">
</p>

<h1 align="center">Dr. Mac</h1>

<p align="center">
  <strong>A friendly Mac app for ClamAV, the open-source antivirus engine.</strong><br>
  Dr. Mac checks your files for viruses, trojans, ransomware and phishing documents, keeps an eye on new downloads and the drives you plug in, and locks away anything it finds. Everything runs on your Mac, with no account and no subscription.
</p>

<p align="center">
  <a href="https://github.com/RossNicholson/dr-mac/releases/latest"><img src="https://img.shields.io/github/v/release/RossNicholson/dr-mac?label=release&color=F6E2A4&labelColor=232428" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-C2E6D6?labelColor=232428" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-6-F6C3B4?labelColor=232428" alt="Swift 6">
  <img src="https://img.shields.io/badge/signed%20%26%20notarized-yes-C3C7F6?labelColor=232428" alt="Signed and notarized">
  <img src="https://img.shields.io/badge/ClamAV-1.5.5-C2E6D6?labelColor=232428" alt="ClamAV 1.5.5">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--2.0--or--later-DCD2F0?labelColor=232428" alt="GPL 2.0 or later licence"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/home-dark.png">
    <img src="docs/home.png" alt="Dr. Mac's Checkup screen: your Mac looks healthy, watching new files is on with 14 checked today, 3,642,949 virus signatures, and Quick scan, Full scan and Choose cards" width="720">
  </picture>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#features">Features</a> ·
  <a href="#what-it-isnt">What it isn't</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="#build-from-source">Build</a>
</p>

---

## Install

```bash
brew tap RossNicholson/tap
brew trust --cask rossnicholson/tap/drmac
brew install --cask drmac
```

Homebrew 7 asks you to trust casks from other taps before installing them. On older versions of Homebrew, skip the `brew trust` line.

Or download the DMG from the [latest release](https://github.com/RossNicholson/dr-mac/releases/latest). Needs macOS 14 Sonoma or later, on Apple silicon or Intel. Dr. Mac is signed and notarized by Apple. More at [rossnicholson.dev/drmac](https://rossnicholson.dev/drmac).

**Updating.** Open **Settings → Check for updates**. Installed with Homebrew, Dr. Mac quits, updates and reopens on its own (or run `brew upgrade --cask drmac`). Installed from the DMG, it asks GitHub for the latest version and opens its download page.

**Full Disk Access.** macOS keeps some folders, like Mail and Messages, private from apps until you allow it. Dr. Mac works without it, but tells you how many folders and files it couldn't look inside, and shows you how to turn it on: System Settings → Privacy & Security → Full Disk Access.

## Features

- **Quick scan.** Downloads, Desktop, mail attachments and the places malware hides to start at login. A minute or two.
- **Full scan.** Your home folder, apps and libraries, plus every external drive plugged in (you can turn drives off). Time Machine drives are always left out.
- **Scan anything.** Pick files or folders, drop them on the window or the Dock icon, or right-click in Finder and choose **Services → Scan with Dr. Mac**. Anything you send while a scan is running waits its turn.
- **Watch new files.** Every new file in Downloads and Desktop, or folders you pick, is checked as soon as it has finished downloading or saving. Folders you unzip or move in are checked too.
- **External drives.** Plug in a USB stick or external drive and Dr. Mac offers to check it, with **Scan** and **Don't ask for this drive** right on the notification. Or have it check every drive straight away, or never.
- **Quarantine.** Threats are moved somewhere they can't run, automatically or when you say. Put a file back, trust it so it's never flagged again, or delete it for good. A long list can be quarantined or marked as fine in one go.
- **Unwanted apps, if you want them.** Optionally flag adware, hacking tools and remote-control apps too. These checks often catch developer tools, game files and browser caches by mistake, so Dr. Mac never quarantines them on its own: you decide.
- **Clear results.** Each threat says what it is (trojan, phishing, adware…) and whether it targets Macs or Windows. Dr. Mac tells you exactly what it couldn't check: files macOS keeps private, files too big for the size limit, or a scan the scanner couldn't finish.
- **Scheduled scans.** Daily or weekly, quick or full, at the hour you pick. If your Mac was asleep, the scan runs the next time it can.
- **Always-current definitions.** Dr. Mac downloads ClamAV's latest signatures from ClamAV's own servers every few hours, and tells you if updates stop getting through.
- **History.** Every scan, what it found and what happened to it.
- **Menu bar panel.** Health at a glance, scan progress, quick and full scans, the watch switch and quarantine. Drag the grip in the bottom-right corner to make it bigger. Closing the window keeps Dr. Mac in the menu bar; it can also open at login.
- **Test it.** One click makes the harmless EICAR test file and shows Dr. Mac catching it.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/found-dark.png">
    <img src="docs/found.png" alt="Scan results: 3 threats found, a Windows trojan already in quarantine, a Mac adware installer and an unwanted app waiting, with Mark all as fine and Quarantine all buttons above them" width="520">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
    <img src="docs/panel.png" alt="The menu bar panel: your Mac looks healthy, last scan 3 hours ago, definitions checked 30 minutes ago, watching new files with 14 checked today, and Quick scan, Full scan, Scan files and Quarantine buttons" width="240">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/quarantine-dark.png">
    <img src="docs/quarantine.png" alt="Quarantine: two files locked away, each with where it came from, what it is, and Put back and Delete buttons" width="380">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/settings-dark.png">
    <img src="docs/settings.png" alt="Settings: folders to watch, quarantine threats automatically, scheduled scan, and what to do when a drive is connected" width="380">
  </picture>
</p>

## What it isn't

ClamAV is good at known malware, including Windows threats you might pass on in mail attachments and booby-trapped documents. It isn't a replacement for macOS's own protection (Gatekeeper and XProtect), which stays on. Watching checks new files in the folders you choose once they arrive; it doesn't hook into macOS to block every file as it opens. No antivirus catches everything.

## How it works

Dr. Mac bundles ClamAV 1.5.5 (Cisco's notarized universal build) inside the app and drives its programs:

- `clamd` holds the signatures in memory while you scan, then shuts down after five idle minutes so it isn't using 1.5 GB of memory in the background (or stays ready, if you prefer). If Dr. Mac quits or crashes, it goes too.
- `freshclam` downloads definitions from `database.clamav.net` into `~/Library/Application Support/Dr. Mac/Definitions`.
- Quarantined files go to `~/Library/Application Support/Dr. Mac/Quarantine`, readable only by you. Put back, a file gets its original permissions again.

## Privacy

Dr. Mac checks your files on your Mac and never sends anything about them anywhere. It only goes online to download ClamAV's virus definitions and to check GitHub for new Dr. Mac releases. It has no analytics or tracking, and no account. Notifications are local. Your settings, history and quarantine stay on your Mac.

## Build from source

You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/RossNicholson/dr-mac.git
cd dr-mac
make test
```

The build downloads the pinned ClamAV release and checks its SHA-256 before using it (`scripts/vendor-clamav.sh`). `make run` builds and opens a development copy signed with the maintainer's Developer ID, so macOS remembers the permissions you give it between builds; to build your own copy, open the project with `xcodegen generate && open DrMac.xcodeproj` and pick your own team. `make screenshots` renders every screen with sample data into `build/screenshots`. Releasing is one command; see [RELEASING.md](RELEASING.md).

## Credits

Every scan is done by **[ClamAV](https://www.clamav.net)**, the open-source antivirus engine from Cisco Talos. Dr. Mac runs its programs and turns their results into the screens you see. If you like the terminal, use ClamAV directly.

The look and the menu bar panel come from [HouseStyle](https://github.com/RossNicholson/mac-house-style), shared with my other Mac apps: [BrewDock](https://github.com/RossNicholson/brewdock), [ClawdBar](https://github.com/RossNicholson/clawdbar), [Mop Up](https://github.com/RossNicholson/mop-up), [KeyBar](https://github.com/RossNicholson/keybar), [Repo Radar](https://github.com/RossNicholson/reporadar), [MacPing](https://github.com/RossNicholson/macping) and [Taurine](https://github.com/RossNicholson/taurine). It uses [Barlow Condensed](https://github.com/jpt/barlow) and [Geist Mono](https://github.com/vercel/geist-font), both under the SIL Open Font Licence.

## Support

Dr. Mac is made by [Ross Nicholson](https://rossnicholson.dev). For help, see the [support page](https://rossnicholson.dev/support) or email support@rossnicholson.dev.

If Dr. Mac gave your Mac a clean bill of health, you can [buy me a coffee](https://buymeacoffee.com/rossnicholson) ☕

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20Ross-F6E2A4?logo=buy-me-a-coffee&labelColor=232428)](https://buymeacoffee.com/rossnicholson)

---

## Licence

Dr. Mac is free software under the [GNU General Public License v2.0 or later](LICENSE).

ClamAV® is © Cisco Systems, Inc. and is licensed under the GNU GPL v2. Dr. Mac runs ClamAV's unmodified programs; the exact source of the bundled copy is attached to every Dr. Mac release. ClamAV is a registered trademark of Cisco. Dr. Mac isn't made by or affiliated with Cisco or the ClamAV project.
