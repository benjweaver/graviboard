#!/bin/sh
set -eu

: "${DEVICE_HOST:?Set DEVICE_HOST to the device SSH address}"
project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
known_hosts=${SSH_KNOWN_HOSTS:-"$project_root/build/device_known_hosts"}
device_user=${DEVICE_USER:-root}
device_port=${DEVICE_PORT:-22}
host_key_alias=${DEVICE_HOST_KEY_ALIAS:-$DEVICE_HOST}

ssh -p "$device_port" -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o HostKeyAlias="$host_key_alias" -o UserKnownHostsFile="$known_hosts" \
    "$device_user@$DEVICE_HOST" <<'REMOTE'
set -eu
package=dev.benjweaver.graviboard
directory=/var/jb/Library/MobileSubstrate/DynamicLibraries
filter=$directory/Graviboard.plist

if /var/jb/usr/bin/dpkg-query -W -f='${Status} ${Version}\n' "$package" 2>/dev/null; then
    test -f "$filter"
    test -f "$directory/Graviboard.dylib"
    echo "Injection filter and dylib are present"
else
    test ! -e "$filter"
    test ! -e "$filter.disabled"
    test ! -e "$directory/Graviboard.dylib"
    echo "$package is not installed and no injection files remain"
fi
REMOTE
