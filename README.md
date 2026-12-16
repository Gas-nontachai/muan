<div align="center">
  <img src="docs/branding/hero.svg" alt="Muan — More fun. Less distraction." width="100%" />

  <p><strong>Your favorite websites. Your favorite devices. One Muan.</strong></p>
  <p>A playful entertainment hub for watching, listening and exploring with fewer distractions.</p>

  <a href="https://github.com/Gas-nontachai/muan/releases/latest"><img src="docs/branding/download.svg" alt="Download Muan" height="40" /></a>

  <p>
    <img src="docs/branding/android.svg" alt="Android" height="30" />
    <img src="docs/branding/tv.svg" alt="Android TV" height="30" />
    <img src="docs/branding/chrome.svg" alt="Chrome Extension" height="30" />
  </p>

  <p><a href="#features">Features</a> · <a href="#get-muan">Installation</a> · <a href="#development">Development</a> · <a href="https://github.com/Gas-nontachai/muan/issues">Report an issue</a></p>
</div>

---

## One hub. Three ways to enjoy.

| 📱 Android | 📺 Android TV | 🧩 Chrome Extension |
| :--- | :--- | :--- |
| Watch and listen on the go. | Bring your favorite websites to the big screen. | Browse with fewer distractions on desktop. |
| PiP, background audio and in-app updates. | D-pad navigation, cursor and phone remote. | AdGuard and site-specific rules. |

## Features

| Feature | Description |
| :--- | :--- |
| **🛡️ Less distraction** | Built-in AdGuard integration and site-specific hiding and skip controls. |
| **🔎 Explore across websites** | Search supported websites and switch between their own results pages. |
| **📲 Phone to TV** | Open a supported website on your TV and use your Android phone as a remote over local Wi-Fi. |
| **🎧 Keep listening** | Picture-in-picture and audio-only playback for compatible Android mobile players. |
| **🔄 Stay up to date** | Download Android updates in-app from GitHub Releases. |
| **🔒 Local by design** | TV pairing works over the local network without an account or cloud service. |

> Playback, search and blocking behavior depend on website and device compatibility. Background playback still needs extended real-device validation.

On Android, use **Share → Muan** in YouTube or another app to open a shared HTTPS link.
YouTube short links keep their video and timestamp; other websites open in Muan's web browser.
If the shared text contains several links, Muan opens the first valid web link.
Muan also handles **Open with** for web URLs and can be selected in Android's default browser settings.
Whether Android shows a chooser depends on existing defaults and verified app links (such as YouTube).
HTTP entry links are upgraded to HTTPS; sites that only support HTTP will not load.

## Get Muan

Download the latest package from [GitHub Releases](https://github.com/Gas-nontachai/muan/releases/latest).

| Platform | Release asset | Installation |
| :--- | :--- | :--- |
| Android | `Muan-vX.Y.Z.apk` | Open the APK and follow Android's installation prompt. |
| Android TV | `Muan-TV-vX.Y.Z.apk` | Transfer the APK to your TV and install it. |
| Chrome | `Muan-vX.Y.Z.zip` | Extract, enable Developer mode at `chrome://extensions`, then select **Load unpacked**. |

Muan is distributed through GitHub Releases, not Google Play or the Chrome Web Store.

## Development

**Built with** Flutter · Dart · Kotlin · JavaScript · AdGuard · GitHub Actions

```sh
flutter pub get
python3 tool/generate_shared.py --check
flutter analyze
flutter test
flutter run
```

The website catalog and design tokens are shared between Android and the Chrome extension. Edit the source files and regenerate assets rather than modifying generated files directly.

| Resource | Description |
| :--- | :--- |
| [Technical documentation](docs/TECHNICAL.md) | Full project structure, release/signing, shared assets, TV pairing, blocking, background playback and migration. |
| [Production readiness](docs/PRODUCTION_READINESS.md) | Cleanup results, verification evidence and unresolved release risks. |
| [Website catalog](assets/catalog/websites.json) | Supported websites, search configuration and site-specific rules. |
| [Design tokens](assets/design/design_tokens.json) | Shared colors and UI constants. |
| [AdGuard integration](tool/adguard/README.md) | Engine, build, licenses and limitations. |
| [Chrome extension](tool/extension/README.md) | Extension build, installation and compatibility. |
| [Android TV performance](tool/android/PERFORMANCE.md) | Playback diagnostics and performance testing. |
| [Release workflow](.github/workflows/release.yml) | Android and Chrome release automation. |

### Migrating from Movie.exe

Muan installs separately from the legacy Movie.exe Android app. Existing settings, history, cookies and logins are not transferred automatically. Keep the old app until you no longer need its data.

## Feedback

Found a bug or have an idea? Open an [issue](https://github.com/Gas-nontachai/muan/issues) or explore the [source code](https://github.com/Gas-nontachai/muan).

---

<div align="center">
  <img src="assets/icon/app_icon.png" alt="Muan mascot" width="76" />
  <h3>Life is better when it's Muan.</h3>
  <p>Made for the joy of entertainment.</p>
  <p><sub>Designed &amp; developed by <a href="https://github.com/Gas-nontachai">Gas-nontachai</a>.</sub></p>
</div>
