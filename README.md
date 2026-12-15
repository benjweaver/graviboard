# Graviboard

A clean-room, open-source Graviboard tweak built natively for modern rootless jailbreaks (`arm64` and `arm64e`, iOS 15 through 18.7, and ready for iOS 26 and 27+).

Shake your device, press or tap empty wallpaper space, or tap/hold the status bar to release your Home Screen or App Library icons, folders, and widgets into a real-time 2D rigid-body physics playground. Grab and fling icons, pull them with finger gravity (scaled by 3D Touch pressure on supported hardware), trigger blasts, switch gravity modes (`Motion`, `Tilt`, `Down`, `Up`, `Zero-G`) with Moon/Earth/Jupiter presets, and shake or lock to snap everything cleanly back to its resting layout.

## Architecture highlights

- **Custom C11 2D OBB physics engine (`Core/PhysicsWorld.c`)** — No `UIDynamicAnimator`. Sequential-impulse OBB collision solver with cached contact manifolds, X-axis sweep-and-prune broadphase, per-body sleeping, dirty-pose transform skipping (`gb_body_consume_render_pose`), Coulomb friction, air resistance damping, blast/explosion impulses, and multi-touch grab/attract/repel/tap-blast across up to 320 bodies.
- **GPU-snapshot `CALayer` stage (`GBPhysicsStageView`)** — Captures two-pass snapshots onto an overlay stage animated via `layer.affineTransform` without mutating `SBIconView.frame` or calling index-based layout setters, preserving iOS 18 free-form grids, widgets, folders (including iOS 26/27+ `UIGlassEffect` backing and optional spilling mini-icons), and dock icons down to the full bottom corners while suppressing Home Screen hold-to-edit while active.
- **App Library (App Drawer) sandbox** — Activate inside the App Library pods view or an expanded category folder to split 2×2 mini-app clusters, pull in off-screen drawer apps, and fade out drawer chrome and wallpaper blur into an open wallpaper canvas.
- **Sensible defaults & rich triggers** — Starts with Status Bar **Hold** enabled (`Shake to Toggle` and `Allow App Launch` off by default), plus universal `SBStatusBarWindow` triggers across Classic, Notched, Dynamic Island, and iPad status bars (Double Tap, Hold, and **3D Touch** on supported hardware), `UIMotionEvent`-matched 50 Hz high-pass shake detection (`Core/ShakeDetector.c`) with Home Screen Shake-to-Undo alert suppression, Wallpaper Press (**3D Touch** with Light/Medium/Firm sensitivity on supported hardware, plus **Haptic Touch**), wallpaper multi-tap, Always Active, and Auto-Reset timer.
- **Forward-compatible guarded hooks** — Every SpringBoard hook in `Tweak/Tweak.xm` is isolated in its own Logos `%group` initialized only when `NSClassFromString` and `class_getInstanceMethod` confirm the target selector exists, paired with Darwin notifications (`com.apple.springboard.lockstate`, `com.apple.springboard.hasBlankedScreen`) and `UIApplicationProtectedDataWillBecomeUnavailable`.
- **Settings & live physics sandbox (`Preferences/`)** — Instant live updates without respringing, Moon/Earth/Jupiter presets, and an interactive **Test Gravity** sandbox inside Settings.
- **Full APT depiction (`Depiction/`)** — Ready-to-publish `package.json`, `sileo.json`, `changelog.md`, icon, header (`1290×806`), banner (`789×444`), and on-device screenshots matching `apt.benjweaver.dev`.

## Build

Requires macOS with Xcode, Theos (`~/theos` or `$THEOS`), `ldid`, `shellcheck`, `xz`, and `node`.

```sh
./scripts/test-core.sh
./scripts/build-packages.sh
./scripts/test-release.sh packages/rootless/dev.benjweaver.graviboard_0.1.3_iphoneos-arm64.deb
```

The rootless `.deb` is written to `packages/rootless/dev.benjweaver.graviboard_0.1.3_iphoneos-arm64.deb`.

## Documentation

- [Architecture](docs/architecture.md)
- [Compatibility](docs/compatibility.md)
- [Deployment and recovery](docs/deployment.md)
- [Testing](docs/testing.md)
- [Release checklist](docs/release-checklist.md)
- [Prior tweaks](docs/prior-tweaks.md)

## License

Licensed under [GPL-3.0-or-later](LICENSE). No third-party tweak source code is incorporated.
