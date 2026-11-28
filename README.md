<p align="center"><img src="docs/icon.png" width="128" alt="Dr. Mac icon"></p>

# Dr. Mac

A friendly Mac app for [ClamAV](https://www.clamav.net), the open-source antivirus engine. Dr. Mac checks your files for viruses, trojans, ransomware and phishing documents, keeps an eye on new downloads, and locks away anything it finds. Everything runs on your Mac, with no account and no subscription.

<p align="center"><img src="docs/screenshot-checkup.png" width="720" alt="Dr. Mac's Checkup screen"></p>

## What it does

- **Quick scan:** Downloads, Desktop, mail attachments and the places malware hides to start at login. A minute or two.
- **Full scan:** your home folder, apps and libraries.
- **Scan anything:** drop files or folders on the window or the Dock icon, or right-click in Finder and choose **Services > Scan with Dr. Mac**.
- **Watch new files:** every new file in Downloads and Desktop (or folders you pick) is checked as soon as it has finished downloading.
- **External drives:** plug in a USB stick or external drive and Dr. Mac offers to check it (or checks it straight away, if you prefer). Full scans check every connected drive too (you can turn that off). Time Machine drives are left alone.
- **Quarantine:** threats are moved somewhere they can't run. You can put a file back, and trust it so it's never flagged again, or delete it for good.
- **Scheduled scans:** daily or weekly, quick or full. If your Mac was asleep, the scan runs the next time it can.
- **Always-current definitions:** Dr. Mac downloads ClamAV's latest signatures from ClamAV's own servers every few hours, and tells you if updates stop getting through.
- **Menu bar panel:** health at a glance, scan progress, quick scan and the watch switch.
- **Test it:** one click makes the harmless EICAR test file and shows Dr. Mac catching it.

<p align="center">
<img src="docs/screenshot-found.png" width="520" alt="Scan results with two threats">
<img src="docs/screenshot-panel.png" width="240" alt="The menu bar panel">
</p>

## What it isn't

ClamAV is good at known malware, including Windows threats you might pass on in mail attachments and booby-trapped documents. It isn't a replacement for macOS's own protection (Gatekeeper and XProtect), which stays on. Folder watching checks new files in the folders you choose; it doesn't hook into the system to block every file as it opens.

## How it works

Dr. Mac bundles ClamAV 1.5.5 (Cisco's notarized universal build) inside the app and drives its programs:

- `clamd` holds the signatures in memory while you scan, then shuts down after five idle minutes so it isn't using 1.5 GB of memory in the background (or stays ready, if you prefer).
- `freshclam` downloads definitions from `database.clamav.net` into `~/Library/Application Support/Dr. Mac/Definitions`.
- Quarantined files go to `~/Library/Application Support/Dr. Mac/Quarantine`, readable only by you.

Dr. Mac doesn't send anything about your files anywhere. Its only network traffic is ClamAV's definition downloads and a check for new Dr. Mac releases on GitHub.

For the best results, give Dr. Mac **Full Disk Access** (System Settings > Privacy & Security), so it can look inside folders like Mail and Messages. It shows you how.

## Install

```bash
brew tap RossNicholson/tap
brew trust --cask rossnicholson/tap/drmac
brew install --cask drmac
```

Homebrew 7 asks you to trust casks from other taps before installing them. On older versions of Homebrew, skip the `brew trust` line.

Or download the DMG from the [latest release](https://github.com/RossNicholson/dr-mac/releases/latest). Needs macOS 14 Sonoma or later, on Apple silicon or Intel. More at [rossnicholson.dev/drmac](https://rossnicholson.dev/drmac).

### Build it yourself

You need Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
brew install xcodegen
git clone https://github.com/RossNicholson/dr-mac.git
cd dr-mac
make test
```

The build downloads the pinned ClamAV release and checks its SHA-256 before using it (`scripts/vendor-clamav.sh`).

## Licence

Dr. Mac is free software under the [GNU General Public License v2.0 or later](LICENSE).

ClamAV® is © Cisco Systems, Inc. and is licensed under the GNU GPL v2. Dr. Mac runs ClamAV's unmodified programs; the exact source of the bundled copy is attached to every Dr. Mac release. ClamAV is a registered trademark of Cisco. Dr. Mac isn't made by or affiliated with Cisco or the ClamAV project.
