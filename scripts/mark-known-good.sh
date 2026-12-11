#!/bin/sh
set -eu

: "${DEVICE_HOST:?Set DEVICE_HOST to the device SSH address}"
project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
known_hosts=${SSH_KNOWN_HOSTS:-"$project_root/build/device_known_hosts"}
device_user=${DEVICE_USER:-root}
device_port=${DEVICE_PORT:-22}
host_key_alias=${DEVICE_HOST_KEY_ALIAS:-$DEVICE_HOST}

if [ ! -f "$known_hosts" ]; then
    echo "Verified SSH known-hosts file missing" >&2
    exit 2
fi

ssh -p "$device_port" -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o HostKeyAlias="$host_key_alias" -o UserKnownHostsFile="$known_hosts" \
    "$device_user@$DEVICE_HOST" "/var/jb/usr/bin/sh -s" <<'REMOTE'
set -eu
archive=/var/mobile/Library/Graviboard/packages
current="$archive/current.deb"
previous="$archive/last-known-good.deb"

if ! test -f "$current"; then
    echo "No package deployed by deploy-package.sh is recorded" >&2
    exit 1
fi
installed=$(/var/jb/usr/bin/dpkg-query -W -f='${Version}' dev.benjweaver.graviboard)
recorded=$(/var/jb/usr/bin/dpkg-deb --field "$current" Version)
if test "$installed" != "$recorded"; then
    echo "Installed version $installed differs from the last deployed package $recorded" >&2
    exit 1
fi
cp -f "$current" "$previous"
echo "Last-known-good package: $recorded"
REMOTE
