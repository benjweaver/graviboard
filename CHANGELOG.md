# Changelog

## 0.1.2 - 2026-12-14

- Full iOS 26 and iOS 27 SpringBoard compatibility: added `SBHomeScreenController` icon-manager event hooks alongside `SBIconController`, added `sharedInstanceForMainDisplayIfExists` fallback for Lock Screen and Cover Sheet state checks, and added per-scene `SBWindowScene` icon-manager, root-folder-controller, and `statusBarManager` lookups.
- Replaced iOS 26-deprecated `UIScreen.mainScreen` and `UIWindowScene.interfaceOrientation` calls with scene/trait-based equivalents (`effectiveGeometry.interfaceOrientation`, context `UIScreen`, and `traitCollection.displayScale`).
- Fixed clipped widget labels when `Hide Icon Labels` is enabled by snapshotting widget cards via `SBIconView.customIconImageViewController`.

## 0.1.1 - 2026-12-11

- Added **3D Touch** as a Status Bar trigger option on hardware with 3D Touch displays (respecting 3D Touch Sensitivity and Light impact haptics), so the Home Screen itself can stay free for 3D Touch icon play.
- Updated out-of-the-box defaults to Status Bar **Hold** enabled, **Shake to Toggle** off, and **Allow App Launch** off for cleaner day-one behavior.

## 0.1.0 - 2026-12-11

- Initial open-source rootless release (`dev.benjweaver.graviboard`) for iOS 15 through 18.7, ready for iOS 26 and 27+.
- Custom C11 2D rigid-body OBB physics engine with cached-manifold sequential impulse solving, X-axis sweep-and-prune broadphase, per-body sleeping, dirty-pose transform skipping, and a GPU-snapshot `CALayer` stage (`-O3`).
- Authentic iOS `UIMotionEvent`-matched 50 Hz high-pass shake detection (Light, Medium, Firm) with Home Screen Shake-to-Undo alert suppression, Wallpaper Press (**3D Touch** with Light/Medium/Firm sensitivity on 3D Touch hardware, or **Haptic Touch**), status-bar double-tap/long-press triggers, wallpaper multi-tap triggers, Always Active mode, and auto-reset timer.
- Gravity modes (`Tilt`, `Down`, `Up`, `Zero Gravity`), planet presets (`Moon`, `Earth`, `Jupiter`), Air Resistance, Activation Explosion Force, Dock & Widget inclusion, Hide Icon Labels, and optional live Status HUD.
- Multi-touch interaction modes (`Grab & Fling`, `Attract`, `Repel`, `Tap Blast`, `Off`) with tunable Finger Force and 3D Touch pressure scaling, plus an interactive Test Gravity sandbox inside Settings with zero-respring updates.
