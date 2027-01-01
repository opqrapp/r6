#!/usr/bin/env bash
set -euo pipefail
here=$(cd -P "$(dirname "$0")" && pwd)
current=$(cd -P "$here/../../.." && pwd)
baseline=${R6_BENCH_BASE:-}
usage() {
    echo "usage: $0 [--compare-timer] [runs 1..100] (--compare-timer excludes R6_BENCH_BASE)" >&2
    exit 2
}
compare_timer=false
if [[ ${1:-} == --compare-timer ]]; then
    [[ -z ${R6_BENCH_BASE+x} ]] || usage
    compare_timer=true
    shift
fi
runs=${1:-5}
[[ $# -le 1 && $runs =~ ^([1-9][0-9]?|100)$ ]] || usage
export PATH="$PATH:$HOME/.blood/bin"
# Keep the fixture home under the checkout, outside symlinked system temporary directories.
mkdir -p "$current/.build"
work=$(mktemp -d "$current/.build/startup.XXXXXXXX")
trap 'find "$work" -depth -delete' EXIT

build_probe() (
    cd -P "$1"
    stage="$work/$2"
    mkdir -p "$stage"
    ui="$PWD/apps/desktop/BloodUI"
    source "$ui/sources.sh"
    desktop_sources "$ui"
    sources+=("$ui"/Tests/Driver/*.blood)
    stage_desktop_workspace "$ui" "$stage" "$here/seed.blood"
    (
        cd "$stage/outline"
        blood --version >&2
        blood build outline --release --target macos-arm64 --emit staticlib --emit-header outline.h -o liboutline.a >&2
    )
    (cd apps/server && go build -o "$stage/r6-sync-server" . && go build -o "$stage/r6-test-fixture" ./cmd/r6-test-fixture)
    mac=$(ui_package_path ui)/mac
    flags=(-O2 -mmacosx-version-min=15.0 -arch arm64 -fobjc-arc -std=c23 -DR6_DESKTOP_BACKEND -DR6_BLOOD_TESTS
           -I"$ui/Native" -I"$stage/outline" -I"$mac" -I"$(xcrun --show-sdk-path)/usr/include/libxml2")
    # Link the test rendering surface without invoking its pre-populated ready fixture.
    xcrun clang "${flags[@]}" -Wno-return-type -Dmain=driver_main -Dhg_os_run=driver_run -Dhg_os_image=driver_image -c "$ui/Tests/WorkspaceDriver.m" -o "$stage/Surface.o"
    xcrun clang "${flags[@]}" -DR6_BLOOD_UNIT -c "$ui/Native/Backend/AccountHost.m" -o "$stage/Accounts.o"
    xcrun clang "${flags[@]}" -DR6_BLOOD_UNIT -c "$ui/Tests/Driver/WorktreeFixture.m" -o "$stage/Fixture.o"
    files=("$ui"/Native/{Measure,ShortcutStorage,FindText,DocumentImages,Updates,ChannelStorage,AccountStorage,LoginListener}.m
           "$ui"/Tests/FindDriver.m)
    for f in "$ui"/Native/Backend/*.m; do
        if [[ $f != */AccountHost.m ]]; then files+=("$f"); fi
    done
    xcrun clang "${flags[@]}" -Wl,-dead_strip "$here/measure.m" "$stage"/*.o "${files[@]}" "$stage/outline/liboutline.a" \
        -framework AppKit -framework CoreText -framework ImageIO -framework Network -framework Security \
        -framework UniformTypeIdentifiers -lsqlite3 -lxml2 -o "$stage/probe"
)

measure_pair() (
    cd -P "$1"
    version=$2
    profile=$3
    trial=$4
    stage="$work/${5:-$version}"
    export R6_TEST_BIN_DIR="$stage"
    source script/desktop_resources.sh
    home=$(mktemp -d "$stage/home.XXXXXXXX")
    contents="$home/Probe.app/Contents"
    mkdir -p "$contents/MacOS" "$contents/Helpers"
    copy_desktop_resources "$contents/Resources" dev
    cp "$stage/probe" "$contents/MacOS/r6"
    cp "$stage/r6-sync-server" "$contents/Helpers/"
    id="com.opqrapp.r6.dev.$(uuidgen)"
    if [[ $profile == saved ]]; then id="$id.sync"; fi
    plutil -create xml1 "$contents/Info.plist"
    plutil -insert CFBundleIdentifier -string "$id" "$contents/Info.plist"
    plutil -insert CFBundleExecutable -string r6 "$contents/Info.plist"
    plutil -insert CFBundleDisplayName -string "닷빔 시작 측정" "$contents/Info.plist"
    for launch in fresh restart; do
        result=$(CFFIXED_USER_HOME="$home" "$contents/MacOS/r6" "$launch" "$version")
        echo "$version,$profile,$trial,$launch,$result"
    done
    find "$home" -depth -delete
)

if [[ -n $baseline ]]; then build_probe "$baseline" before; fi
build_probe "$current" after
echo 'version,profile,trial,launch,data_start_ms,first_scene_ms,ready_ms,first_input_ms,notifications,timer_polls,login_prompts'
for ((i=1; i<=runs; i++)); do
    if [[ $compare_timer == true ]]; then
        # Both conditions use the same current probe and differ only in observer registration.
        if ((i%2)); then measure_pair "$current" timer saved "$i" after; fi
        measure_pair "$current" events saved "$i" after
        if ((i%2==0)); then measure_pair "$current" timer saved "$i" after; fi
        continue
    fi
    for profile in local saved; do
        # Alternate the order so both versions run under comparable machine load.
        if [[ -n $baseline ]] && ((i%2)); then measure_pair "$baseline" before "$profile" "$i"; fi
        measure_pair "$current" after "$profile" "$i"
        if [[ -n $baseline ]] && ((i%2==0)); then measure_pair "$baseline" before "$profile" "$i"; fi
    done
done
