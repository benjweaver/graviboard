#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 version" >&2
    exit 2
fi

case "$1" in
    ''|*[!A-Za-z0-9.+:~_-]*) exit 1 ;;
esac
