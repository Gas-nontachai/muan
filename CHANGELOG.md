# Changelog

Notable user-facing changes are recorded here, newest first, following
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Historical summaries below are based on changes between Git tags, not device-test results.

## [Unreleased]

## [1.2.11] - 2026-12-31

### Added
- Add secure TV pairing and confirmation for TV remote control.

### Changed
- Improve TV discovery, connection handling, remote controls and browser handoff.

## [1.2.10]

### Fixed
- Hide 037HDD banners and pop-ups in the app and Chrome extension, including ads that reappear after the page loads.

## [1.2.9] - 2026-12-19

### Fixed
- Screen-off playback support for continued media playback
  when the device is locked.

## [1.2.8] - 2026-12-18

### Added
- Filter Explore websites by category and show compact category labels on site cards.
- Pull down to refresh web pages on Android and iOS.
- Open Favorites and Watch Later from a dedicated save button, with saved-state indicators.

### Changed
- Refresh Explore with a Muan header and a separate search field.
- Edit search terms directly on the search screen and combine source tabs with browser tools in one row.
- Keep Back and Home in consistent top positions, with bottom web navigation controls on mobile.
- Move less-used browser commands into a single tools menu.

### Fixed
- Remove the unused leading inset from scrollable search tabs.
- Reuse the existing Android activity when opening incoming links, including while using picture-in-picture.

## [1.2.7] - 2026-12-16

### Added
- Add a final Explore card for Google web search, with HTTPS search results opening inside Muan.
- Receive shared web links through Android's Share menu, including YouTube short links and playback timestamps.
- Support Android's Open with menu and default browser selection for web links, upgrading incoming HTTP links to HTTPS.

### Changed
- Improve the in-app update dialog layout and version display.

### Fixed
- Map the Google search shortcut to the bundled web icon so catalog icon validation passes in CI and release builds retain the icon.

## [1.2.6] - 2026-12-14

### Changed
- Make discovered TVs the primary connection option, with device cards, search feedback, retry guidance and collapsible manual IP entry.

### Fixed
- Request nearby-device access when using TV connection on Android 17, including builds targeting an older Android SDK, and offer a shortcut to permission settings when access is denied.
- Prevent website icons from flickering while typing a search query on Explore, while keeping live filtering in Favorites and History.

## [1.2.5]

### Fixed
- Keep 037HDD search results in the app when the website uses its new domain.

## [1.2.4]

### Added
- Show release changes in the in-app update dialog, with skipped versions available as expandable sections.
- Link to release history and keep the latest APK available when older release notes cannot be loaded.

### Changed
- Refresh the release page with Muan branding, prominent platform download buttons and collapsible installation guides.
- Maintain release changes in this single changelog, shared by GitHub Releases and the in-app update dialog.

## [1.2.3]

### Added
- Detect and control compatible media players inside iframes.
- Support Spotify track information and cover artwork in media playback controls.
- Show previous and next actions in picture-in-picture when the player supports them.

### Changed
- Improve Spotify playback detection, skip controls and button availability handling.
- Refine picture-in-picture eligibility and media runtime initialization.

## [1.2.2]

### Changed
- Simplify saved-page reading and removal to use the same data handling.
- Standardize system Back handling in the in-app browser.

### Fixed
- Keep valid saved pages available when another stored entry is damaged.
- Remove a height constraint that limited the Chrome extension popup.

## [1.2.1]

### Added
- Android phone app shortcuts for frequently visited websites and favorites.
- Local website usage statistics to rank shortcut destinations, with a reset option in Settings.

### Changed
- Redesign the Chrome extension popup with Explore, Protection and About views, plus AdGuard controls.
- Refresh the README with Muan branding and a separate technical guide.

## [1.2.0]

### Added
- Spotify in the website catalog, with the navigation permissions needed to open it.

### Changed
- Refresh Muan app icons and Android TV branding.
- Allow websites to appear in multiple categories for browsing and filtering.

### Fixed
- Prevent playback from stopping while Android is preparing to enter picture-in-picture mode.
