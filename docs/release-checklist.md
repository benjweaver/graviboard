# Release Checklist

- [x] Host C11 unit tests (`PhysicsWorld`, `ShakeDetector`, `GravityConfig`) pass with `-O2` and ASan/UBSan.
- [x] Rootless `.deb` built for `arm64` and `arm64e` with `minos 15.0` and zero `-Wall -Wextra -Werror` warnings.
- [x] `scripts/test-release.sh` passes package metadata, Mach-O slice, icon dimension, plist lint, shellcheck, mock deployment, and depiction JSON checks.
- [x] Capture on-device screenshots (`Depiction/screenshots/*.png`) and list them in `Depiction/package.json`.
- [x] Install and verify on iPhone XS Max (`iOS 18.7`, `22H20`, Dopamine + ElleKit); check `scripts/list-crashes.sh` for zero SpringBoard/Preferences crashes.
- [x] Tag GitHub release (`v0.1.0`) with attached rootless `.deb` and publish via `./scripts/publish-apt.sh v0.1.0`.
