#!/bin/sh
# Publishes a tagged release to the package repository at apt.benjweaver.dev
# (github.com/benjweaver/apt): adds the release's rootless .deb, syncs
# Depiction/package.json, CHANGELOG.md, icon, header/banner art, and any
# screenshots, then builds the repository index and commits/pushes.
#
#   ./scripts/publish-apt.sh v0.1.0            # publish
#   ./scripts/publish-apt.sh --dry-run v0.1.0  # show what would change
set -eu

usage() {
    echo "Usage: $0 [--dry-run] vX.Y.Z" >&2
    exit 2
}

dry_run=0
if [ "${1:-}" = "--dry-run" ]; then
    dry_run=1
    shift
fi
[ "$#" -eq 1 ] || usage
tag=$1
case "$tag" in
    v[0-9]*) ;;
    *) usage ;;
esac
version=${tag#v}

root=$(cd "$(dirname "$0")/.." && pwd)
repository=${APT_REPOSITORY:-benjweaver/apt}
package_id=$(awk -F': *' '$1 == "Package" { print $2; exit }' "$root/control")

if ! grep -q "^## $version " "$root/CHANGELOG.md"; then
    echo "CHANGELOG.md has no section for $version" >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT INT TERM

gh release download "$tag" --repo benjweaver/graviboard-rootless \
    --pattern '*_iphoneos-arm64.deb' --dir "$work/release"
set -- "$work"/release/*.deb
if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
    echo "Release $tag must have exactly one rootless .deb" >&2
    exit 1
fi
deb=$1
name=$(basename "$deb")

if [ "$("$root/scripts/package-field.sh" "$deb" Package)" != "$package_id" ] ||
    [ "$("$root/scripts/package-field.sh" "$deb" Version)" != "$version" ]; then
    echo "$name is not $package_id $version" >&2
    exit 1
fi

gh repo clone "$repository" "$work/apt" -- --quiet
target="$work/apt/debs/$name"
if [ -e "$target" ] && ! cmp -s "$deb" "$target"; then
    echo "$repository already has a different $name; refusing to replace it" >&2
    exit 1
fi
cp "$deb" "$target"

mkdir -p "$work/apt/packages/$package_id" \
    "$work/apt/public/icons" \
    "$work/apt/public/art/$package_id" \
    "$work/apt/public/screenshots"

cp "$root/Depiction/package.json" "$work/apt/packages/$package_id/package.json"
cp "$root/Artwork/icon-master.png" "$work/apt/public/icons/$package_id.png"
cp "$root/Depiction/art/header.png" "$work/apt/public/art/$package_id/header.png"
cp "$root/Depiction/art/banner.png" "$work/apt/public/art/$package_id/banner.png"

if [ -d "$root/Depiction/screenshots" ]; then
    for shot in "$root/Depiction/screenshots"/*.png; do
        [ -f "$shot" ] && cp "$shot" "$work/apt/public/screenshots/"
    done
fi

awk '
    /^## / { keep = ($2 != "Unreleased" && $2 !~ /-/) }
    keep { print }
' "$root/CHANGELOG.md" > "$work/apt/packages/$package_id/changelog.md"

(cd "$work/apt" && node scripts/build.mjs > /dev/null)

cd "$work/apt"
git add debs "packages/$package_id" "public/icons/$package_id.png" "public/art/$package_id" public/screenshots
if git diff --cached --quiet; then
    echo "$repository already has $name and its depiction; nothing to publish"
    exit 0
fi
git diff --cached --stat
if [ "$dry_run" -eq 1 ]; then
    echo "Dry run: not committing or pushing"
    exit 0
fi
git commit --quiet -m "Add Graviboard $version

The package attached to graviboard-rootless's $tag release, SHA-256
$(shasum -a 256 "$target" | cut -c1-64)."
git push --quiet
echo "Published $name to $repository"
