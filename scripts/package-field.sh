#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 package.deb Field" >&2
    exit 2
fi

package=$1
field=$2
archive=$(ar -t "$package" | awk '/^control\.tar(\..+)?$/ { print; exit }')
if [ -z "$archive" ]; then
    echo "Package has no control archive: $package" >&2
    exit 1
fi

ar -p "$package" "$archive" | tar -xOf - ./control | awk -v field="$field" '
    index($0, field ":") == 1 {
        sub("^[^:]+:[[:space:]]*", "")
        print
        found = 1
        exit
    }
    END { if (!found) exit 1 }
'
