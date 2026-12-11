#!/bin/sh
set -eu

project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_root"

if [ "$#" -ne 0 ]; then
    echo "Usage: $0" >&2
    exit 2
fi

make THEOS_PACKAGE_SCHEME=rootless clean FINALPACKAGE=1
make THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_ARCH=iphoneos-arm64 \
    THEOS_PACKAGE_DIR=packages/rootless package FINALPACKAGE=1

echo "Built rootless package under packages/rootless/."
