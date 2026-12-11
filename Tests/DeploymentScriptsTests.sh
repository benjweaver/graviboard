#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 package.deb" >&2
    exit 2
fi

project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
source_package=$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

"$project_root/scripts/validate-package-version.sh" '1:0.1.0-1'
if "$project_root/scripts/validate-package-version.sh" "0.1'; touch /tmp/unsafe; #"; then
    fail "Unsafe package version was accepted"
fi

temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/graviboard-deploy-tests.XXXXXX")
trap '[ -n "${KEEP_TEST_ROOT:-}" ] || rm -rf "$temporary_directory"' EXIT HUP INT TERM

make_package() {
    version=$1
    work="$temporary_directory/package-$version"
    mkdir -p "$work/control"
    (cd "$work" && ar -x "$source_package")
    tar -xzf "$work/control.tar.gz" -C "$work/control"
    sed "s/^Version: .*/Version: $version/" "$work/control/control" > "$work/control/control.new"
    mv "$work/control/control.new" "$work/control/control"
    rm "$work/control.tar.gz"
    (cd "$work/control" && COPYFILE_DISABLE=1 tar -czf ../control.tar.gz .)
    data_member=$(ar -t "$source_package" | grep '^data\.tar')
    (cd "$work" && ar -rcS "$temporary_directory/$version.deb" debian-binary control.tar.gz "$data_member")
}
make_package 1.0.0
make_package 2.0.0
make_package 3.0.0
good="$temporary_directory/1.0.0.deb"
untested="$temporary_directory/2.0.0.deb"
next="$temporary_directory/3.0.0.deb"

device="$temporary_directory/device"
tools="$device/var/jb/usr/bin"
dynamic_libraries="$device/var/jb/Library/MobileSubstrate/DynamicLibraries"
archive="$device/var/mobile/Library/Graviboard/packages"
installed_record="$device/installed-version"
mkdir -p "$tools" "$dynamic_libraries" "$device/var/jb/tmp"

write_tool() {
    printf '#!/bin/sh\n%s\n' "$2" > "$tools/$1"
    chmod +x "$tools/$1"
}
write_tool sh 'exec /bin/sh "$@"'
write_tool dpkg-deb "[ \"\$1\" = --field ] && exec \"$project_root/scripts/package-field.sh\" \"\$2\" \"\$3\"; exit 2"
write_tool dpkg "
set -eu
case \"\$1\" in
    -i)
        version=\$(\"$project_root/scripts/package-field.sh\" \"\$2\" Version)
        [ \"\$version\" != \"\${MOCK_DPKG_FAIL_VERSION:-}\" ] || exit 1
        printf '%s' \"\$version\" > \"$installed_record\"
        : > \"$dynamic_libraries/Graviboard.plist\"
        : > \"$dynamic_libraries/Graviboard.dylib\"
        ;;
    -r)
        rm -f \"$installed_record\" \"$dynamic_libraries/Graviboard.plist\" \\
            \"$dynamic_libraries/Graviboard.dylib\"
        ;;
    *) exit 2 ;;
esac"
write_tool dpkg-query "
[ -f \"$installed_record\" ] || exit 1
format=\${2#-f=}
version=\$(cat \"$installed_record\")
printf '%s' \"\$format\" | sed -e \"s/\\\${Status}/install ok installed/\" \\
    -e \"s/\\\${Version}/\$version/\" -e 's/\\\\n/\\n/'"
for tool in sbreload uicache uiopen killall; do
    write_tool "$tool" 'exit 0'
done

mock_bin="$temporary_directory/bin"
mkdir "$mock_bin"
ln -s "$project_root/Tests/fixtures/mock-transport.sh" "$mock_bin/ssh"
ln -s "$project_root/Tests/fixtures/mock-transport.sh" "$mock_bin/scp"
known_hosts="$temporary_directory/known_hosts"
transport_log="$temporary_directory/transport.log"
: > "$known_hosts"
: > "$transport_log"

export MOCK_TRANSPORT_LOG="$transport_log"
export MOCK_DEVICE_ROOT="$device"
export DEVICE_HOST=192.0.2.1
export SSH_KNOWN_HOSTS="$known_hosts"
PATH="$mock_bin:$PATH"
export PATH

installed_version() {
    cat "$installed_record" 2>/dev/null || echo none
}
deploy() {
    "$project_root/scripts/deploy-package.sh" "$@" > "$temporary_directory/output.log" 2>&1
}

if deploy "$next"; then fail "First deployment succeeded without a rollback package"; fi
grep -F 'No last-known-good package is available' "$temporary_directory/output.log" >/dev/null ||
    fail "First deployment did not explain the missing rollback package"
[ "$(installed_version)" = none ] || fail "First deployment installed a package anyway"

(ROLLBACK_PACKAGE="$good" deploy "$next") || fail "Deployment with a rollback package failed"
[ "$(installed_version)" = 3.0.0 ] || fail "Expected 3.0.0 installed, found $(installed_version)"
cmp -s "$archive/last-known-good.deb" "$good" || fail "Rollback package was not saved"
cmp -s "$archive/current.deb" "$next" || fail "Deployed package was not recorded as current"
grep -F '<StrictHostKeyChecking=yes>' "$transport_log" >/dev/null || fail "Host key checking not enforced"
grep -F '<HostKeyAlias=192.0.2.1>' "$transport_log" >/dev/null || fail "Host key alias not set"

deploy "$untested" || fail "Second deployment failed"
[ "$(installed_version)" = 2.0.0 ] || fail "Expected 2.0.0 installed"
cmp -s "$archive/last-known-good.deb" "$good" ||
    fail "Deployment promoted the replaced, unverified build to last-known-good"

if (MOCK_DPKG_FAIL_VERSION=3.0.0 deploy "$next"); then fail "Failed install reported success"; fi
[ "$(installed_version)" = 1.0.0 ] || fail "Failed install did not restore last-known-good"

if "$project_root/scripts/mark-known-good.sh" > "$temporary_directory/output.log" 2>&1; then
    fail "mark-known-good accepted an installed version that differs from current.deb"
fi

if (MOCK_CORRUPT_UPLOAD=1 deploy "$next"); then fail "Corrupted upload was installed"; fi
[ "$(installed_version)" = 1.0.0 ] || fail "Corrupted upload changed the installed package"

deploy "$next" || fail "Redeployment failed"
"$project_root/scripts/mark-known-good.sh" > "$temporary_directory/output.log" 2>&1 ||
    fail "mark-known-good failed: $(cat "$temporary_directory/output.log")"
cmp -s "$archive/last-known-good.deb" "$next" || fail "mark-known-good did not save the installed build"
"$project_root/scripts/verify-device-state.sh" > /dev/null || fail "verify-device-state failed while installed"

filter="$dynamic_libraries/Graviboard.plist"
"$project_root/scripts/rollback.sh" disable > /dev/null
[ ! -e "$filter" ] && [ -f "$filter.disabled" ] || fail "disable did not move the injection filter"
deploy "$untested" || fail "Deployment before reinstall failed"
"$project_root/scripts/rollback.sh" reinstall > /dev/null
[ "$(installed_version)" = 3.0.0 ] || fail "reinstall did not restore last-known-good"
[ -f "$filter" ] && [ ! -e "$filter.disabled" ] || fail "reinstall did not restore the filter"
"$project_root/scripts/rollback.sh" uninstall > /dev/null
[ "$(installed_version)" = none ] || fail "uninstall left the package installed"
[ ! -e "$filter" ] && [ ! -e "$filter.disabled" ] || fail "uninstall left an injection filter"
[ ! -e "$device/var/mobile/Library/Graviboard" ] || fail "uninstall left the package archive"
"$project_root/scripts/verify-device-state.sh" > /dev/null || fail "verify-device-state failed after uninstall"

echo "Deployment script tests passed"
