# iOS IPA builder (no local Xcode required)

Builds an **unsigned** `.ipa` on a GitHub-hosted macOS runner. You sign it at
install time with Sideloadly using your paid developer certificate.

This exists because macOS Monterey 12.7.6 caps out at Xcode 14.2, and this
machine has only the Command Line Tools — which ship no iOS SDK at all.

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
