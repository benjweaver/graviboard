---
name: verify
description: Run Graviboard's host tests, build and validate the package, and list the checks that need a device. Use before committing a code change, and when asked to verify a change to this project.
---

# Verify Graviboard

This is a Theos tweak for SpringBoard, not an Xcode app. "Verified" means the host
tests pass, the package builds with no warnings and passes validation, and hooked
behavior has been seen on a jailbroken test device.

## Build and test

Needs Xcode, Theos (`$THEOS`, or `$HOME/theos`), `ldid`, `dpkg`, `xz`, `shellcheck`,
and `node`. Run from the repository root, in order.

1. `./scripts/test-core.sh`
   Proves the physics world, shake detector, and gravity settings in plain C, optimized
   and under AddressSanitizer and UndefinedBehaviorSanitizer. If it prints that the
   sanitizers are unavailable, report that.
2. `./scripts/build-packages.sh`
   Proves the tweak and preference bundle compile for arm64 and arm64e with `-Werror`,
   and writes a rootless package to `packages/rootless/`. Also read the output for
   linker warnings, which `-Werror` does not catch.
3. `./scripts/test-release.sh "packages/rootless/dev.benjweaver.graviboard_$(awk '/^Version:/{print $2}' control)_iphoneos-arm64.deb"`
   Proves the package's structure, architectures, minimum iOS, icons, and plists, runs
   the deploy and rollback scripts against a stand-in device (no real one is touched),
   runs `shellcheck`, checks the depiction JSON, and repeats the host tests. Naming the
   version keeps an older package from being validated by mistake.

## Checks that need a real run

Only on a jailbroken test device the owner has approved for this package, never a
personal daily device. Ask before installing anything. Read `docs/deployment.md` first
for the rollback package and recovery, then follow `docs/testing.md` and
`docs/release-checklist.md`.

- Each trigger the change touches (shake, status bar, wallpaper press, multi-tap).
- Icons, folders, and widgets returning to their exact places, in portrait and rotated.
- Immediate reset on lock, page swipe, folder open, edit mode, and app launch.
- The App Library, if the change touches it.
- Settings and Test Gravity with VoiceOver and larger text, in light and dark, with
  text contrast of at least 4.5:1.
- SpringBoard staying up, with no new crash report.

Don't run `scripts/deploy-package.sh` without that approval, or
`scripts/publish-apt.sh` to verify a change.

## Report

Say which commands ran and whether each passed, whether there were warnings, whether
sanitizers ran, which device and iOS version any live check used, and what was not run.
Host tests and package validation say nothing about SpringBoard injection.
