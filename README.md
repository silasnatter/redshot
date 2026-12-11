# Redshot

A screenshot tool for macOS, inspired by [Greenshot](https://getgreenshot.org) for Windows.
Native Swift/AppKit app that lives in the menu bar (red viewfinder icon).

## Features

**Capture**

| Action | Default hotkey |
|---|---|
| Capture region (frozen screen, magnifier, window detection) | ⌃⇧4 |
| Capture full screen (screen under the mouse or all screens) | ⌃⇧3 |
| Capture active window (including covered parts, optional shadow) | ⌃⇧5 |
| Capture last region again | ⌃⇧6 |

Hotkeys can be changed in Settings. (Macs have no Print Screen key, and ⌘⇧3/4/5 belong to the system.)

While selecting a region: click a window to capture it, drag to select a region,
Space toggles window detection, Z toggles the magnifier, arrow keys move the pointer by one pixel (⇧ = 10 px),
Esc or right-click cancels.

**Destinations after capture** – destination menu at the mouse pointer (default), editor, save directly,
clipboard, Save As…, open in default app, print. Greenshot-style filename patterns:
`${YYYY} ${MM} ${DD} ${hh} ${mm} ${ss} ${title} ${user} ${hostname} ${NUM}`; formats PNG, JPG, HEIC, TIFF.

**Editor** – Rectangle (R), Ellipse (E), Line (L), Arrow (A), Freehand (F), Text (T), Speech bubble (S),
Counter (I), Highlight (H: text marker / area / grayscale / magnify), Pixelate/Blur (O), Crop (C), Select (V).
Each tool remembers its own colors and sizes; elements can be moved, resized, duplicated and brought
to front / sent to back. Effects: drop shadow, torn edges, border, grayscale, invert, rotate
(effects merge the annotations into the image; undo restores them). Undo/redo, zoom, share menu, print.

Not included (compared to Greenshot): upload plugins (Imgur etc.), email, OCR, scrolling capture.

## Build & install

Requirements: macOS 14+, Xcode Command Line Tools.

```sh
./build.sh            # builds build/Redshot.app
./build.sh install    # also copies it to /Applications and launches it
```

On first launch macOS asks for **Screen & System Audio Recording** permission
(System Settings › Privacy & Security). Restart Redshot once after granting it.

> Note: without a developer certificate the app is signed ad-hoc, so macOS forgets the permission after
> every rebuild. Fix: create a self-signed certificate named "Redshot" (type: Code Signing) in Keychain Access;
> `build.sh` picks it up automatically (or set `REDSHOT_SIGN_IDENTITY="Name"`).

## Launch at login

Enable "Launch Redshot at login" in Redshot's settings (menu bar icon › Settings… › General),
or from the terminal:

```sh
/Applications/Redshot.app/Contents/MacOS/Redshot --register-login-item     # enable
/Applications/Redshot.app/Contents/MacOS/Redshot --unregister-login-item   # disable
```

The entry shows up under System Settings › General › Login Items.

## Project structure

```
Sources/Redshot/
  main.swift                  entry point (+ command line options)
  App/                        AppDelegate (status menu, main menu), settings, hotkeys, self-test
  Capture/                    ScreenCaptureKit capture, region selection overlay, capture flow & destination menu
  Output/                     saving, clipboard, printing, filename patterns, notifications
  Editor/                     editor window (SwiftUI bars), canvas, annotation elements, effects, undo
  Preferences/                settings window incl. hotkey recorder
Resources/Info.plist          bundle configuration (menu bar app, image document types)
scripts/make-icon.swift       generates the app icon
build.sh                      builds, signs and installs Redshot.app
```

## Development

Headless self-test: `.build/debug/Redshot --selftest out.png` renders every annotation type into a PNG.

## License & credits

Redshot is an independent macOS implementation inspired by Greenshot's feature set; it contains no Greenshot code.
