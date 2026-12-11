# Deployment and Recovery

Deployment scripts mirror the SSH safety model used in `restore-3d-touch`:

- Always verifies package identity (`dev.benjweaver.graviboard`), architecture (`iphoneos-arm64`), SHA-256 checksums, and SSH host keys (`StrictHostKeyChecking=yes` with `build/device_known_hosts`).
- Never stores device IP addresses or credentials in the repository.

## Initial deployment

```sh
DEVICE_HOST=<device-ip> ROLLBACK_PACKAGE=packages/rootless/dev.benjweaver.graviboard_0.1.0_iphoneos-arm64.deb \
  ./scripts/deploy-package.sh packages/rootless/dev.benjweaver.graviboard_0.1.0_iphoneos-arm64.deb
```

## Mark verified build as known-good

```sh
DEVICE_HOST=<device-ip> ./scripts/mark-known-good.sh
```

## Emergency recovery

- Disable injection immediately and respring:
  ```sh
  DEVICE_HOST=<device-ip> ./scripts/rollback.sh disable
  ```
- Reinstall last-known-good build:
  ```sh
  DEVICE_HOST=<device-ip> ./scripts/rollback.sh reinstall
  ```
- Remove package and archive completely:
  ```sh
  DEVICE_HOST=<device-ip> ./scripts/rollback.sh uninstall
  ```
