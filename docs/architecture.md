# Architecture

Graviboard is split into four layers:

1. **Pure-C Core (`Core/`)**
   - `PhysicsWorld.h/.c`: Fixed-capacity (`GB_MAX_BODIES = 320`), zero-heap-allocation 2D rigid-body OBB physics engine using cached contact manifolds, X-axis sweep-and-prune broadphase, per-body sleeping (`gb_body_consume_render_pose`), sequential-impulse solving with Coulomb friction, air resistance damping, wall containment, spring-damper grab-and-fling, radial attract/repel fields, and point blast impulses.
   - `ShakeDetector.h/.c`: iOS `UIMotionEvent`-matched 50 Hz high-pass shake state machine (`0.65` scale, optional Z inclusion on iPad, 2-sample high-pass, 10-sample moving average, 6-state detector, `0.85s` cooldown, Light/Medium/Firm sensitivity).
   - `GravityConfig.h/.c` & `Preferences.h`: Preference key constants, defaults and clamping, hardware 3D Touch model/threshold checks (`gb_device_model_has_3d_touch`, `gb_3d_touch_should_trigger`), adaptive status-bar hit-band helper (`gb_status_bar_hit_band_height`), RGBA8888 2×2 mini-app cluster extraction (`gb_extract_mini_icon_rects_rgba`), and OS version gate (`major_version >= 15`).

2. **SpringBoard Tweak (`Tweak/`)**
   - `GBPhysicsController.m`: Manages preferences, Darwin observers (`com.apple.springboard.lockstate`, `com.apple.springboard.hasBlankedScreen`, `dev.benjweaver.graviboard.preferences/changed`), shared `CMMotionManager`, `CADisplayLink` (up to 120 Hz on ProMotion), two-pass GPU-snapshot `GBPhysicsStageView` (`CALayer` `affineTransform` updates down to full bottom corners), Home Screen and App Library (`SBHLibraryViewController` / `SBHLibraryPodFolderView`) activation including 2×2 mini-app cluster extraction from category pod cards, `GBForcePressGestureRecognizer` (3D Touch wallpaper trigger), universal `SBStatusBarWindow` / `SBWindowSceneStatusBarManager` triggers, and active-state hold-to-edit suppression.
   - `Tweak.xm`: Runtime-guarded Logos `%group` hooks for `SBIconListView`, `SBRootFolderView`, `SBFolderView`, `SBRootFolderController`, `SBIconController`, `SBHomeScreenController`, `SBLockScreenManager`, `SBCoverSheetPresentationManager`, `SBIconView`, `SBHomeScreenWindow`, `SBStatusBarWindow` / `UIStatusBarWindow`, `UIApplication._shakeToUndoEnabledForWindow:`, `SBHLibraryViewController`, `SBHLibraryPodFolderView`, and `SBHLibrarySearchController`.

3. **Settings PreferenceBundle (`Preferences/`)**
   - `RootListController.m` + plists (`Root`, `Triggers`, `Physics`, `Advanced`): Native `PSListController` hierarchy with live Darwin notification posting and Reset to Defaults.
   - `GravityTestController.m`: Self-contained `PSViewController` physics sandbox sharing `Core/PhysicsWorld.c` so users can preview changes immediately inside Settings.

4. **Packaging, Artwork & APT Depiction (`Artwork/`, `Depiction/`, `scripts/`)**
   - `Artwork/make-icon.swift` & `Artwork/make-package-art.swift`: Generate all vector icons (`1024`, `29`, `58`, `87`) and Sileo header (`1290×806`) / banner (`789×444`) art.
   - `Depiction/`: `package.json`, `sileo.json`, `changelog.md`, and `art/` formatted for `apt.benjweaver.dev`.
