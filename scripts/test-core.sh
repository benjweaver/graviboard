#!/bin/sh
set -eu

project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_root"
mkdir -p build

compile() {
    output=$1
    shift
    clang -std=c11 -Wall -Wextra -Werror "$@" -lm -o "$output"
}

compile_sanitized() {
    output=$1
    shift
    compile "$output" -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer "$@"
}

printf 'int main(void) { return 0; }\n' > build/sanitizer-probe.c
if compile_sanitized build/sanitizer-probe build/sanitizer-probe.c 2>/dev/null; then
    sanitizers_available=true
else
    sanitizers_available=false
    echo "AddressSanitizer/UndefinedBehaviorSanitizer unavailable; sanitized runs skipped" >&2
fi
rm -f build/sanitizer-probe build/sanitizer-probe.c

run_suite() {
    name=$1
    shift
    compile "build/$name-tests" -O2 "$@"
    "build/$name-tests"
    if [ "$sanitizers_available" = true ]; then
        compile_sanitized "build/$name-tests-sanitized" "$@"
        ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=halt_on_error=1 \
            "build/$name-tests-sanitized"
    fi
}

run_suite PhysicsWorld Core/PhysicsWorld.c Tests/PhysicsWorldTests.c
run_suite ShakeDetector Core/ShakeDetector.c Core/GravityConfig.c Tests/ShakeDetectorTests.c
run_suite GravityConfig Core/GravityConfig.c Tests/GravityConfigTests.c
