# Changelog

## 0.1.0 - 2026-12-11

- Initial open-source rootless release (`dev.benjweaver.graviboard`) for iOS 15 through 18.7, ready for iOS 26 and 27+.
- Custom C11 2D rigid-body OBB physics engine with cached-manifold sequential impulse solving, X-axis sweep-and-prune broadphase, per-body sleeping, dirty-pose transform skipping, and a GPU-snapshot `CALayer` stage (`-O3`).
- Authentic iOS `UIMotionEvent`-matched 50 Hz high-pass shake detection (Light, Medium, Firm) with Home Screen Shake-to-Undo alert suppression, Wallpaper Press (**3D Touch** with Light/Medium/Firm sensitivity on 3D Touch hardware, or **Haptic Touch**), status-bar double-tap/long-press triggers, wallpaper multi-tap triggers, Always Active mode, and auto-reset timer.
- Gravity modes (`Tilt`, `Down`, `Up`, `Zero Gravity`), planet presets (`Moon`, `Earth`, `Jupiter`), Air Resistance, Activation Explosion Force, Dock & Widget inclusion, Hide Icon Labels, and optional live Status HUD.
- Multi-touch interaction modes (`Grab & Fling`, `Attract`, `Repel`, `Tap Blast`, `Off`) with tunable Finger Force and 3D Touch pressure scaling, plus an interactive Test Gravity sandbox inside Settings with zero-respring updates.
