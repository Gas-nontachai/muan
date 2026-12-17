# Recent apps and PiP checks

Required behavior: opening Recent apps keeps playback running without entering
PiP or closing Recent apps. Selecting another app then enters PiP. Home also
enters PiP. Returning to Muan restores its normal layout.

## Current evidence

Test device: Xiaomi 23049PCD8G, Android API 35, Preview package
`com.nonthachai.muan.tvpreview`.

- Original code called `command("stop")` when Recent apps stopped the activity.
- Keeping eligible video playback alive fixes that stop; the user confirmed it.
- Selecting another app still does not enter PiP on this device.
- Device checks on 2026-12-09: `recents` passed, `switched` failed (still playing,
  no pinned task), and `home` passed. The temporary callback trace recorded only
  `onStop()` during Recent apps -> another app: neither `onUserLeaveHint()` nor
  `onPictureInPictureRequested()` was delivered. Home entered PiP automatically.
  An experimental explicit PiP request handler did not change the switch result
  because it was not called; it and its logs were removed.
- Calling PiP from `onPause()` returned `false`, including with auto-enter disabled.
- The system-dialog broadcast with reason `fs_gesture` arrives before pause.
  Entering PiP there succeeded but prevented opening Recent apps, so that approach
  was removed. All temporary logging and receiver code were removed too.

## Manual device checks

Start video playback in Muan. Open Recent apps and leave it visible, then run:

```sh
python3 tool/android/check_pip.py --serial 59c2d110 recents
```

Confirm visually that Recent apps remains usable. Select another app, wait for
the transition to finish, then run:

```sh
python3 tool/android/check_pip.py --serial 59c2d110 switched
```

Return to Muan and confirm the page layout restores. With video playing, press
Home and run:

```sh
python3 tool/android/check_pip.py --serial 59c2d110 home
```

The checks read ADB state only: they do not press buttons, launch apps, install
APKs, or change device settings. They require the app's media session to report
PLAYING and check its own task's pinned state. They do not verify advancing video
frames, audio output, or that the Recent apps screen is visible; inspect those
visually. Use `--package com.nonthachai.muan` for a release installation.

Run parser/checker tests without a device:

```sh
python3 -m unittest tool.tests.test_check_pip -v
```

## Shared links while in PiP

`MainActivity` uses `singleTask` so incoming `ACTION_SEND` and `ACTION_VIEW`
requests return to the existing playback activity through `onNewIntent()`.
The shared-link route replaces the previous browser page, whose media owner
is detached when it is popped.

On a connected device, start playback and enter PiP. Record
`adb -s SERIAL shell dumpsys activity activities`, share a different HTTPS link
to Muan, and record the same dump again. Verify that the original MainActivity
record is reused, only one MainActivity exists for the tested package, and its
task is no longer pinned. Visually confirm that the new link opens once in full
screen and the old media stops, including its audio.

Repeat with Open with (`ACTION_VIEW`), multiple consecutive shares, a cold app
launch, and an app running in the background without PiP. Check Back navigation,
returning from another app, re-entering PiP, and the audio-only PiP action.
These checks require a device; parser tests alone cannot verify activity reuse
or audible playback. The shared-link PiP scenario has not yet been verified on
a device.

## Remaining investigation

The request callback hypothesis was tested and did not explain this device's
behavior: no callback arrived on selection. A next investigation should compare
the same sequence in another PiP-capable video app on this device and on a stock
Android device, to distinguish launcher behavior from app configuration. Do not
force PiP at gesture start or infer a completed app switch from a timer.

Android documents that a PiP request callback may require an explicit call to
`enterPictureInPictureMode()`. The default callback can fall back to
`onUserLeaveHint()`, while Muan's current `leave()` only explicitly enters PiP
below API 31. This is a candidate path to investigate, not a confirmed explanation
for the Xiaomi launcher behavior. The trace above does not support adding such
an override as a fix for this device.

References:

- [PiP request callback](https://developer.android.com/reference/android/app/Activity#onPictureInPictureRequested())
- [PiP entry and lifecycle](https://developer.android.com/develop/ui/views/picture-in-picture)
