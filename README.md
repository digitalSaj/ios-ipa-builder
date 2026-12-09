# dPlay

An iOS app for browsing WebDAV servers and streaming video from them, built
without local Xcode — macOS Monterey caps out at Xcode 14.2, and this machine
has only the Command Line Tools, which ship no iOS SDK. CI does the compiling.

## What it does

- Save multiple WebDAV servers; **HTTP and HTTPS** both supported
- Passwords stored in the **Keychain**, never in UserDefaults
- Browse folders via `PROPFIND`, with filter, pull-to-refresh and file-type icons
- Stream video with the system player: scrubbing, AirPlay, Picture-in-Picture
- **Fill / Fit / Stretch** scaling, defaulting to Fill; remembered between launches
- Controls auto-hide after 2.5s of playback; tap to bring them back
- Sort folders by name or date, newest first; the choice is remembered
- Settings for preferred audio and subtitle language, subtitle size, default
  scaling and folder sort order; matching tracks are selected automatically
  when a video starts
- Non-media files hidden by default
- Poster art from TVmaze (free, no key) and optionally TMDB (free key),
  cached on device in two tiers
- Reopens the folder you were last browsing, with the Back chain intact
- Per-server opt-in for self-signed certificates
- Test Connection button on the server form, with specific error messages

## Known limits

- **MKV, AVI, WebM, WMV and FLV play through libvlc**, which decodes in
  software — noticeably more battery and heat than the AVFoundation path. Files
  routed that way are tagged "VLC" in the browser. MP4, M4V, MOV and HLS use
  AVFoundation and hardware decoding.
- **Passwords travel in the URL for VLC-routed files**, because libvlc cannot
  set request headers. AVFoundation files use an Authorization header.
- **Self-signed certificates don't work for playback.** AVFoundation runs its
  own TLS stack outside URLSession, so the per-server trust override reaches
  browsing but not streaming. Use HTTP or a real certificate.
- `NSAllowsArbitraryLoads` is enabled so arbitrary `http://` hosts are
  reachable. This relaxes App Transport Security app-wide.

## One-time setup

First time using git and GitHub? Follow **[SETUP.md](SETUP.md)** — it walks
through every command, including creating the repo and downloading the built
IPA, without needing SSH keys or access tokens.

Already set up? Push to `main` and collect the `App-unsigned-ipa` artifact from
the Actions run, or `gh run download --name App-unsigned-ipa`.

## Installing on the iPhone

Use [Sideloadly](https://sideloadly.io) — it runs on Monterey. Plug the phone
in, drag the `.ipa` in, enter your Apple ID, and install. Sideloadly injects
your certificate and a provisioning profile carrying the device UDID, so the
unsigned IPA from CI is exactly the right input.

With a paid developer account the install stays valid for **one year**.

First launch: **Settings → General → VPN & Device Management**, and trust the
developer profile.

## Changing the bundle identifier

Edit `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml`. With a paid account, use a
prefix from a Team ID you control. Keep it stable across builds — changing it
makes iOS treat the result as a different app and install it alongside the old
one rather than upgrading it.

## Layout

```
project.yml                     XcodeGen spec — build settings, bundle ID, SDK target
Sources/AppMain.swift           @main entry point
Sources/ContentView.swift       the UI
.github/workflows/build-ipa.yml CI: generate project -> build -> package -> upload
```

No `.xcodeproj` is committed. XcodeGen regenerates it in CI from `project.yml`,
which keeps the repo free of the merge-conflict-prone `project.pbxproj`.

## Notes

- Deployment target is **iOS 16.0**, so the app runs on far more than just the
  iPhone 17 Pro Max. Raise it in `project.yml` if you want newer-only APIs.
- The build produces arm64 for physical devices (`-sdk iphoneos`). It will not
  run in a simulator, which is fine — you have no Xcode to run one.
- Entitlements that need a real provisioning profile (push notifications,
  HealthKit, App Groups) must also be configured in the Apple Developer portal
  and picked up by Sideloadly at sign time. Say the word and I'll wire the
  entitlements file in.
