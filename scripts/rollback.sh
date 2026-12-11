#!/bin/sh
set -eu

: "${DEVICE_HOST:?Set DEVICE_HOST to the device SSH address}"
action=${1:-disable}
project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
known_hosts=${SSH_KNOWN_HOSTS:-"$project_root/build/device_known_hosts"}
device_user=${DEVICE_USER:-root}
device_port=${DEVICE_PORT:-22}
host_key_alias=${DEVICE_HOST_KEY_ALIAS:-$DEVICE_HOST}

case "$action" in
    disable|reinstall|uninstall) ;;
    *)
        echo "Usage: DEVICE_HOST=host $0 [disable|reinstall|uninstall]" >&2
        exit 2
        ;;
esac

ssh -p "$device_port" -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o HostKeyAlias="$host_key_alias" -o UserKnownHostsFile="$known_hosts" \
    "$device_user@$DEVICE_HOST" \
    "/var/jb/usr/bin/sh -s '$action'" <<'REMOTE'
set -eu
action=$1
filter=/var/jb/Library/MobileSubstrate/DynamicLibraries/Graviboard.plist
disabled=$filter.disabled
archive=/var/mobile/Library/Graviboard
previous=$archive/packages/last-known-good.deb

disable_injection() {
    if test -f "$filter"; then
        mv "$filter" "$disabled"
    fi
}

case "$action" in
    disable)
        disable_injection
        ;;
    reinstall)
        disable_injection
        if ! test -f "$previous"; then
            echo "No last-known-good package is available" >&2
            exit 1
        fi
        /var/jb/usr/bin/dpkg -i "$previous"
        rm -f "$disabled"
        test -f "$filter"
        ;;
    uninstall)
        disable_injection
        /var/jb/usr/bin/dpkg -r dev.benjweaver.graviboard
        rm -f "$disabled"
        rm -rf "$archive"
        ;;
esac

/var/jb/usr/bin/sbreload
REMOTE
