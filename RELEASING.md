# Releasing Dr. Mac

Releases are automated. **One command:**

```
make release VERSION=1.2.3
```

That bumps the version, commits, tags `v1.2.3`, and pushes. GitHub Actions then
builds, **signs**, **notarizes**, **staples**, publishes the GitHub release, and
bumps the Homebrew cask — then re-downloads the asset and verifies its sha256 +
notarization before declaring success.

**Don't** run `scripts/release.sh --publish` by hand: pushing a tag already
triggers CI, which is the single source of truth. To build a local notarized
test DMG, use `make build` (or `scripts/release.sh` with no arguments).

## Why this is hard to get wrong
- `make release` refuses to run on a dirty tree, off `main`, with a malformed
  version, or a tag that already exists.
- CI fails fast with a clear message if any required secret is missing.
- CI aborts if the pushed tag doesn't match the version that was actually built.
- Notarization is a hard gate — an un-notarized build cannot ship.
- The publish step is idempotent (safe to re-run after a transient failure).
- After publishing, CI re-downloads the asset and checks its sha256 + notarization.

## Required repo secrets
Settings → Secrets and variables → Actions. The same six are used by all the
Mac apps:

| Secret | What it is |
|---|---|
| `DEVELOPER_ID_P12_BASE64` | base64 of the Developer ID Application `.p12` |
| `P12_PASSWORD` | the `.p12` export password |
| `NOTARY_API_KEY_P8_BASE64` | base64 of the App Store Connect `.p8` |
| `NOTARY_KEY_ID` | the notary key's ID |
| `NOTARY_ISSUER_ID` | the notary issuer ID |
| `TAP_PUSH_TOKEN` | fine-grained PAT, `contents:write` on `RossNicholson/homebrew-tap` only. One token, "Homebrew tap push (all apps)", is shared by all the Mac apps; it expires 17 Oct 2027 |


## Dr. Mac specifics
- **ClamAV is fetched at build time.** `scripts/vendor-clamav.sh` downloads
  Cisco's notarized universal ClamAV pkg and the matching source tarball into
  `Vendor/`, checks both SHA-256s, and keeps only `clamd`, `freshclam`,
  `clamscan` and their libraries. CI needs network access for this.
- **Updating ClamAV:** change the version and both hashes in
  `scripts/vendor-clamav.sh`, run `make vendor && make test` (the scanner test
  runs the real engine against EICAR), then click through every screen. When
  Cisco marks the bundled version end-of-life, freshclam says so and Dr. Mac
  shows "engine out of date", so keep an eye on ClamAV releases.
- **Signing:** ClamAV's programs and dylibs are Mach-O files inside
  `Contents/Resources/clamav`. The "Bundle ClamAV engine" build phase signs
  them with the hardened runtime, and `release.sh` refuses to ship unless each
  one is Developer ID signed.
- **GPL source:** every GitHub release gets the exact ClamAV source tarball
  (`ClamAV-x.y.z-source.tar.gz`) attached next to the DMG.
- The DMG's file name is `DrMac-x.y.z.dmg` (no space or dot) although the app
  is `Dr. Mac.app`.
