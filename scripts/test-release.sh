#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 package.deb" >&2
    exit 2
fi

project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_root"

./scripts/test-core.sh
./scripts/validate-package.sh "$1"
./Tests/DeploymentScriptsTests.sh "$1"
shellcheck scripts/*.sh Tests/DeploymentScriptsTests.sh Tests/fixtures/mock-transport.sh
plutil -lint \
    Tweak/Graviboard.plist \
    Preferences/Resources/Info.plist \
    Preferences/Resources/Root.plist \
    Preferences/Resources/Triggers.plist \
    Preferences/Resources/Physics.plist \
    Preferences/Resources/Advanced.plist \
    layout/Library/PreferenceLoader/Preferences/Graviboard.plist
node -e "
    const fs = require('node:fs');
    JSON.parse(fs.readFileSync('Depiction/package.json', 'utf8'));
    const sileo = JSON.parse(fs.readFileSync('Depiction/sileo.json', 'utf8'));
    if (sileo.class !== 'DepictionTabView') throw new Error('Invalid sileo.json root class');
"
if [ -d .git ]; then
    git diff --check
fi

echo "Release tests passed"
