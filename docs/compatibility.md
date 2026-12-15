# Compatibility

- **Package architecture:** `iphoneos-arm64` rootless (`/var/jb`), containing fat Mach-O binaries with both `arm64` and `arm64e` slices (`minos 15.0`).
- **Firmware dependency:** `firmware (>= 15.0)` with no upper cap, so package managers accept installation on iOS 15–18.7 as well as iOS 26 and 27+.
- **Jailbreaks / injectors:** Compatible with rootless jailbreaks using ElleKit or Substitute/Substrate (`mobilesubstrate`, `preferenceloader`), including Dopamine and palera1n rootless.
- **Primary target device:** iPhone XS Max (`iPhone11,6`, `arm64e`) on iOS 18.7 (`22H20`).
- **Additional device report (2026-12-15):** Ben tested Graviboard on an iPhone 11 running iOS 27.2.1 and reported that it worked. Individual feature and trigger results were not recorded.
- **Forward compatibility (iOS 26 / 27+):**
  - No `UIDynamicAnimator` or index-based icon origin setters (`originForIconAtIndex:`).
  - All private SpringBoard hooks live in separate Logos `%group` blocks guarded by `NSClassFromString` and `class_getInstanceMethod`, including both `SBIconController` (iOS 15–18) and `SBHomeScreenController` (iOS 26/27+) icon-manager event hooks.
  - Runtime SpringBoard lookups handle iOS 26/27+ renames cleanly: `sharedInstanceForMainDisplayIfExists` on `SBLockScreenManager` and `SBCoverSheetPresentationManager`, per-scene `SBWindowScene.homeScreenController` / `iconController` and `windowScene.statusBarManager` when legacy embedded-display singletons are absent, and `UIWindowScene.effectiveGeometry.interfaceOrientation` + context `UIScreen` / `traitCollection.displayScale`.
  - Widget snapshots honor `Hide Labels` via `SBIconView.customIconImageViewController.viewIfLoaded` to avoid clipped widget labels on iOS 26/27.
  - Every private selector call checks `respondsToSelector:` and falls back gracefully if renamed or removed.
