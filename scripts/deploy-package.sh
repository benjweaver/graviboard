#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: DEVICE_HOST=host $0 package.deb" >&2
    exit 2
fi
: "${DEVICE_HOST:?Set DEVICE_HOST to the device SSH address}"

project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
known_hosts=${SSH_KNOWN_HOSTS:-"$project_root/build/device_known_hosts"}
device_user=${DEVICE_USER:-root}
device_port=${DEVICE_PORT:-22}
host_key_alias=${DEVICE_HOST_KEY_ALIAS:-$DEVICE_HOST}
package=$1
expected_package=dev.benjweaver.graviboard
rollback_package=${ROLLBACK_PACKAGE:-}

if [ ! -f "$package" ] || [ ! -f "$known_hosts" ]; then
    echo "Package or verified SSH known-hosts file missing" >&2
    exit 2
fi

package_id=$("$project_root/scripts/package-field.sh" "$package" Package)
package_arch=$("$project_root/scripts/package-field.sh" "$package" Architecture)
package_version=$("$project_root/scripts/package-field.sh" "$package" Version)
if [ "$package_id:$package_arch" != "$expected_package:iphoneos-arm64" ]; then
    echo "Unexpected package identity: $package_id $package_arch" >&2
    exit 2
fi
if ! "$project_root/scripts/validate-package-version.sh" "$package_version"; then
    echo "Package version contains unsupported characters: $package_version" >&2
    exit 2
fi

package_hash=$(shasum -a 256 "$package" | awk '{print $1}')
package_hash_prefix=$(printf '%.16s' "$package_hash")
remote_stage="/var/jb/tmp/graviboard-$package_hash_prefix.deb"
rollback_hash=none
rollback_version=none
remote_rollback=none

"$project_root/scripts/validate-package.sh" "$package"

if [ -n "$rollback_package" ]; then
    "$project_root/scripts/validate-package.sh" --rollback "$rollback_package"
    rollback_id=$("$project_root/scripts/package-field.sh" "$rollback_package" Package)
    rollback_arch=$("$project_root/scripts/package-field.sh" "$rollback_package" Architecture)
    rollback_version=$("$project_root/scripts/package-field.sh" "$rollback_package" Version)
    if [ "$rollback_id:$rollback_arch" != "$expected_package:iphoneos-arm64" ]; then
        echo "Unexpected rollback package identity: $rollback_id $rollback_arch" >&2
        exit 2
    fi
    if ! "$project_root/scripts/validate-package-version.sh" "$rollback_version"; then
        echo "Rollback version contains unsupported characters: $rollback_version" >&2
        exit 2
    fi
    rollback_hash=$(shasum -a 256 "$rollback_package" | awk '{print $1}')
    rollback_hash_prefix=$(printf '%.16s' "$rollback_hash")
    remote_rollback="/var/jb/tmp/graviboard-rollback-$rollback_hash_prefix.deb"
fi

scp -P "$device_port" -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o HostKeyAlias="$host_key_alias" -o UserKnownHostsFile="$known_hosts" "$package" \
    "$device_user@$DEVICE_HOST:$remote_stage"
if [ "$remote_rollback" != none ]; then
    scp -P "$device_port" -o BatchMode=yes -o StrictHostKeyChecking=yes \
        -o HostKeyAlias="$host_key_alias" -o UserKnownHostsFile="$known_hosts" \
        "$rollback_package" \
        "$device_user@$DEVICE_HOST:$remote_rollback"
fi
ssh -p "$device_port" -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o HostKeyAlias="$host_key_alias" -o UserKnownHostsFile="$known_hosts" \
    "$device_user@$DEVICE_HOST" \
    "/var/jb/usr/bin/sh -s '$remote_stage' '$package_hash' '$package_version' '$remote_rollback' '$rollback_hash' '$rollback_version'" <<'REMOTE'
set -eu
stage=$1
expected_hash=$2
expected_version=$3
rollback_stage=$4
expected_rollback_hash=$5
expected_rollback_version=$6
archive=/var/mobile/Library/Graviboard/packages
current="$archive/current.deb"
previous="$archive/last-known-good.deb"

hash_file() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    elif command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        echo "No SHA-256 tool is available on the device" >&2
        exit 1
    fi
}

actual_hash=$(hash_file "$stage")
test "$actual_hash" = "$expected_hash"
test "$(/var/jb/usr/bin/dpkg-deb --field "$stage" Package)" = dev.benjweaver.graviboard
test "$(/var/jb/usr/bin/dpkg-deb --field "$stage" Architecture)" = iphoneos-arm64
test "$(/var/jb/usr/bin/dpkg-deb --field "$stage" Version)" = "$expected_version"

mkdir -p "$archive"
if test "$rollback_stage" != none; then
    test "$(hash_file "$rollback_stage")" = "$expected_rollback_hash"
    test "$(/var/jb/usr/bin/dpkg-deb --field "$rollback_stage" Package)" = dev.benjweaver.graviboard
    test "$(/var/jb/usr/bin/dpkg-deb --field "$rollback_stage" Architecture)" = iphoneos-arm64
    test "$(/var/jb/usr/bin/dpkg-deb --field "$rollback_stage" Version)" = "$expected_rollback_version"
    cp -f "$rollback_stage" "$previous"
elif ! test -f "$previous"; then
    echo "No last-known-good package is available; set ROLLBACK_PACKAGE, or run mark-known-good.sh after verifying the installed build" >&2
    exit 1
fi
cp -f "$stage" "$archive/$expected_version.deb"

if ! /var/jb/usr/bin/dpkg -i "$stage"; then
    if test -f "$previous"; then
        /var/jb/usr/bin/dpkg -i "$previous" || true
    fi
    exit 1
fi

cp -f "$stage" "$current"
rm -f "$stage"
if test "$rollback_stage" != none; then rm -f "$rollback_stage"; fi
echo "Installed dev.benjweaver.graviboard $expected_version"
if test -f "$previous"; then
    echo "Rollback package: $previous"
fi
REMOTE

echo "Installed package. Restart SpringBoard (sbreload) to load the updated tweak."
