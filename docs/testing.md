# Testing

## Host unit tests

Run optimized (`-O2`) and sanitized (`-fsanitize=address,undefined`) C11 unit tests for `PhysicsWorld`, `ShakeDetector`, and `GravityConfig`:

```sh
./scripts/test-core.sh
```

## Release validation

Run core tests, `.deb` structural/Mach-O/icon/plist validation, mock SSH deployment/rollback tests, `shellcheck`, `plutil -lint`, and depiction JSON checks:

```sh
./scripts/test-release.sh packages/rootless/dev.benjweaver.graviboard_0.1.0_iphoneos-arm64.deb
```

## On-device verification checklist

- Shake on Home Screen to activate physics; tilt device in portrait and rotated orientations; shake again to spring back.
- Verify iOS 18 free-form grid gaps and multi-size widgets return to exact resting coordinates.
- Grab and fling individual icons; drag empty space for finger gravity (and test 3D Touch force scaling on XS Max).
- Confirm immediate reset on screen lock, page swipe, folder open, edit mode, and app launch.
- Open Settings → Graviboard → Test Gravity and verify live slider/switch changes without respringing.
