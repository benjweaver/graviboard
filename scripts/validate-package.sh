#!/bin/sh
set -eu

rollback_package=false
while [ "$#" -gt 1 ]; do
    case "$1" in
        --rollback)
            rollback_package=true
            shift
            ;;
        *) break ;;
    esac
done
if [ "$#" -ne 1 ]; then
    echo "Usage: $0 [--rollback] package.deb" >&2
    exit 2
fi

expected_architecture=iphoneos-arm64
expected_minimum_os=15.0
expected_minimum_firmware='firmware (>= 15.0)'
install_prefix=var/jb

package=$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")
if [ ! -f "$package" ]; then
    echo "Package not found: $package" >&2
    exit 1
fi

for tool in ar tar xz plutil lipo strings grep awk sips xcrun node; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "Required tool not found: $tool" >&2
        exit 1
    fi
done

temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/graviboard-package.XXXXXX")
trap 'rm -rf "$temporary_directory"' EXIT HUP INT TERM
mkdir "$temporary_directory/control" "$temporary_directory/data"

members=$(ar t "$package")
printf '%s\n' "$members" | grep -qx 'debian-binary' || {
    echo "Missing debian-binary member" >&2
    exit 1
}

extract_member() {
    case "$1" in
        *.tar.gz) ar p "$package" "$1" | tar -xz -C "$2" ;;
        *.tar.xz) ar p "$package" "$1" | xz -dc | tar -xf - -C "$2" ;;
        *.tar.lzma) ar p "$package" "$1" | xz --format=lzma -dc | tar -xf - -C "$2" ;;
        *.tar.bz2) ar p "$package" "$1" | tar -xj -C "$2" ;;
        *.tar.zst)
            if ! command -v zstd >/dev/null 2>&1; then
                echo "zstd is required to inspect this package" >&2
                exit 1
            fi
            ar p "$package" "$1" | zstd -dc | tar -xf - -C "$2"
            ;;
        *.tar) ar p "$package" "$1" | tar -xf - -C "$2" ;;
    esac
}

archive_pattern='\.tar(\.(gz|xz|lzma|bz2|zst))?$'
control_member=$(printf '%s\n' "$members" | grep -E "^control$archive_pattern" | head -n 1 || true)
if [ -z "$control_member" ]; then
    echo "No supported control.tar archive member found" >&2
    exit 1
fi
data_member=$(printf '%s\n' "$members" | grep -E "^data$archive_pattern" | head -n 1 || true)
if [ -z "$data_member" ]; then
    echo "No supported data.tar archive member found" >&2
    exit 1
fi
extract_member "$control_member" "$temporary_directory/control"
extract_member "$data_member" "$temporary_directory/data"

control_file="$temporary_directory/control/control"
if [ ! -f "$control_file" ]; then
    echo "Missing Debian control file" >&2
    exit 1
fi
field() {
    awk -F ': ' -v key="$1" '$1 == key { print substr($0, length(key) + 3); exit }' "$control_file"
}
package_id=$(field Package)
version=$(field Version)
architecture=$(field Architecture)
depends=$(field Depends)
dependency_present() {
    printf '%s\n' "$depends" | awk -F ',' -v expected="$1" '
        {
            for (i = 1; i <= NF; i++) {
                dependency = $i
                sub(/^[[:space:]]+/, "", dependency)
                sub(/[[:space:]]+$/, "", dependency)
                if (dependency == expected) found = 1
            }
        }
        END { exit found ? 0 : 1 }
    '
}
[ "$package_id" = "dev.benjweaver.graviboard" ] || {
    echo "Unexpected Package field: ${package_id:-missing}" >&2
    exit 1
}
[ -n "$version" ] || { echo "Missing Version field" >&2; exit 1; }
[ "$architecture" = "$expected_architecture" ] || {
    echo "Unexpected Architecture field: ${architecture:-missing}" >&2
    exit 1
}
dependency_present "$expected_minimum_firmware" || {
    echo "Missing minimum firmware dependency: $expected_minimum_firmware" >&2
    exit 1
}
dependency_present 'mobilesubstrate' || {
    echo "Missing mobilesubstrate dependency" >&2
    exit 1
}
dependency_present 'preferenceloader' || {
    echo "Missing preferenceloader dependency" >&2
    exit 1
}
if printf '%s\n' "$depends" | grep -qF 'firmware (<<'; then
    echo "Unexpected upper firmware cap in Depends: $depends" >&2
    exit 1
fi

data_root="$temporary_directory/data"
install_root="$data_root/$install_prefix"
tweak_directory="$install_root/Library/MobileSubstrate/DynamicLibraries"
preference_loader_directory="$install_root/Library/PreferenceLoader/Preferences"
preference_bundle="$install_root/Library/PreferenceBundles/GraviboardPrefs.bundle"
tweak="$tweak_directory/Graviboard.dylib"
[ -f "$tweak" ] || { echo "Missing rootless tweak dylib" >&2; exit 1; }
[ -f "$tweak_directory/Graviboard.plist" ] || {
    echo "Missing tweak filter plist" >&2
    exit 1
}
[ -f "$preference_loader_directory/Graviboard.plist" ] || {
    echo "Missing PreferenceLoader entry" >&2
    exit 1
}
[ -f "$preference_bundle/Info.plist" ] && [ -f "$preference_bundle/Root.plist" ] || {
    echo "Missing preference bundle metadata" >&2
    exit 1
}
if [ "$rollback_package" = false ]; then
    [ -f "$preference_bundle/Triggers.plist" ] &&
        [ -f "$preference_bundle/Physics.plist" ] &&
        [ -f "$preference_bundle/Advanced.plist" ] || {
        echo "Missing Triggers, Physics, or Advanced preference metadata" >&2
        exit 1
    }
    preference_entry="$preference_loader_directory/Graviboard.plist"
    entry_icon=$(plutil -extract entry.icon raw "$preference_entry")
    [ "$entry_icon" = "icon.png" ] || {
        echo "Unexpected PreferenceLoader icon: ${entry_icon:-missing}" >&2
        exit 1
    }
    for icon_spec in 'icon.png:29' 'icon@2x.png:58' 'icon@3x.png:87'; do
        icon_name=${icon_spec%%:*}
        icon_size=${icon_spec##*:}
        icon_path="$preference_bundle/$icon_name"
        [ -f "$icon_path" ] || { echo "Missing Settings icon: $icon_name" >&2; exit 1; }
        width=$(sips -g pixelWidth "$icon_path" | awk '/pixelWidth:/ { print $2 }')
        height=$(sips -g pixelHeight "$icon_path" | awk '/pixelHeight:/ { print $2 }')
        alpha=$(sips -g hasAlpha "$icon_path" | awk '/hasAlpha:/ { print $2 }')
        [ "$width:$height:$alpha" = "$icon_size:$icon_size:yes" ] || {
            echo "Unexpected Settings icon properties for $icon_name: $width x $height, alpha $alpha" >&2
            exit 1
        }
    done
fi

for plist in \
    "$tweak_directory/Graviboard.plist" \
    "$preference_loader_directory/Graviboard.plist" \
    "$preference_bundle/Info.plist" \
    "$preference_bundle/Root.plist" \
    "$preference_bundle/Triggers.plist" \
    "$preference_bundle/Physics.plist" \
    "$preference_bundle/Advanced.plist"; do
    plutil -lint "$plist" >/dev/null || {
        echo "Invalid plist: ${plist#"$data_root"/}" >&2
        exit 1
    }
done

architectures=$(lipo -archs "$tweak")
case " $architectures " in *" arm64 "*) ;; *) echo "Tweak lacks arm64: $architectures" >&2; exit 1 ;; esac
case " $architectures " in *" arm64e "*) ;; *) echo "Tweak lacks arm64e: $architectures" >&2; exit 1 ;; esac
for binary_architecture in arm64 arm64e; do
    minimum_os=$(xcrun vtool -show-build -arch "$binary_architecture" "$tweak" |
        awk '/minos/ { print $2; exit }')
    [ "$minimum_os" = "$expected_minimum_os" ] || {
        echo "Unexpected $binary_architecture minimum OS: ${minimum_os:-missing}" >&2
        exit 1
    }
done

preference_architectures=$(lipo -archs "$preference_bundle/GraviboardPrefs")
case " $preference_architectures " in *" arm64 "*) ;;
    *) echo "Preference bundle lacks arm64: $preference_architectures" >&2; exit 1 ;;
esac
case " $preference_architectures " in *" arm64e "*) ;;
    *) echo "Preference bundle lacks arm64e: $preference_architectures" >&2; exit 1 ;;
esac

if strings "$tweak" | grep -qF 'UIDynamicAnimator'; then
    echo "Unexpected UIDynamicAnimator symbol in tweak binary" >&2
    exit 1
fi

project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
if [ -f "$project_root/Depiction/package.json" ]; then
    node -e "
        const fs = require('node:fs');
        const info = JSON.parse(fs.readFileSync(process.argv[1], 'utf8'));
        for (const key of ['summary', 'description', 'compatibility', 'devices', 'icon', 'header', 'banner', 'tint']) {
            if (!info[key] || typeof info[key] !== 'string') {
                throw new Error('Missing or invalid Depiction/package.json field: ' + key);
            }
        }
    " "$project_root/Depiction/package.json"
fi

echo "Package validation passed: $package_id $version (rootless; $architecture; $architectures)"
