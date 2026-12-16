# Changelog

## 0.1.4 - 2026-12-15

- **Smoother App Library physics**: tightened the drawer fill budget (~44% filled) with non-overlapping spawn placement and gentler initial impulses for generous open airspace, expanded solver capacity to 4096 contacts and 10 velocity iterations with capped Baumgarte bias and smoothed mass scaling, and isolated active-stage gestures so App Library pull-to-search or swipe gestures never interrupt icon drags.
- **Lighter mini-icon gravity & air drag**: small/mini icons (`< 44 pt`) now experience gentler size-scaled gravity and higher aerodynamic linear and angular drag so they drift and flutter naturally around full-size icons and widgets.
- **Upgraded touch play & non-3D-Touch parity**: upgraded finger fields to screen-wide blended `1/r + 1/r²` falloff, added live hold-to-charge (`1.30–3.0×` over `0.85s`) and touch-radius scaling on non-3D-Touch devices (in both SpringBoard and Settings **Test Gravity**), refined grab/fling release velocity with stationary hold decay, added a playful empty-space tap pop (when wallpaper tap trigger is Off), and guarded active Finger Gravity play against accidental Haptic Touch deactivation.
- **Simplified App Library Settings**: removed the redundant **Include All Drawer Apps** toggle from Settings so including all apps across every App Library category is always-on default behavior when **Enable in App Library** is on.

## 0.1.3 - 2026-12-15

- **App Library (App Drawer) physics sandbox**: activate Graviboard inside the App Library pods view or an expanded category folder, splitting each pod's 2×2 mini-app cluster into individual floating mini-icons, spawning all remaining installed drawer apps across scrolled-off categories (keeping primary pod apps full-size and overflow apps mini-sized), and smoothly fading out App Library chrome and wallpaper blur so the live wallpaper becomes an open icon sandbox canvas until deactivation.
- **Home Screen Folder Mini Icons**: opt-in toggle under *Home Screen Behavior* that spills a folder's mini-apps into the physics arena while the empty folder glass shell (and label when labels are shown) tumbles alongside them.
- **New Settings controls**: added **Folder Mini Icons** under *Home Screen Behavior* and a dedicated **App Library** section with **Enable in App Library** and **Include All Drawer Apps** toggles (with Reset to Defaults support).
- **Folder visuals & iOS 26/27+ polish**: added dynamic `UIGlassEffect` glass backing for folder snapshots on iOS 26/27+ (with thin-material fallback) so folders stay solid during gravity, and fixed SpringBoard folder labels not hiding when **Hide Icon Labels** is enabled.
- **Physics capacity & mini-icon interaction**: expanded engine limits to 320 bodies and 2048 contacts with adaptive mini-icon sizing and a 40×40 pt hit-test pass for easy grabbing of mini-apps.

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
