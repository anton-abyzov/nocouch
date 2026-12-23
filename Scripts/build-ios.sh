#!/bin/zsh
set -eu
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
platform="${CHIAKI_PLATFORM:-ios-simulator}"
configuration="${CONFIGURATION:-debug}"
swift_command="${SWIFT:-swift}"
case "$platform" in
    ios)
        sdk_name=iphoneos
        triple=arm64-apple-ios
        ;;
    ios-simulator)
        sdk_name=iphonesimulator
        triple=arm64-apple-ios-simulator
        ;;
    *)
        echo 'CHIAKI_PLATFORM must be ios or ios-simulator' >&2
        exit 1
        ;;
esac
case "$configuration" in
    debug|release) ;;
    *) echo 'CONFIGURATION must be debug or release' >&2; exit 1 ;;
esac
export CHIAKI_PLATFORM="$platform"
if [[ "${CHIAKI_SKIP_CORE:-0}" != 1 ]]; then
    "$project_dir/Scripts/build-core.sh"
fi
sdk_path="$(xcrun --sdk "$sdk_name" --show-sdk-path)"
scratch_path="$project_dir/.build/$platform"
swift_flags=()
if [[ "${CHIAKI_APP_STORE:-0}" == 1 ]]; then
    scratch_path="$project_dir/.build/app-store-$platform"
    swift_flags=(-Xswiftc -DCHIAKI_APP_STORE)
fi
if [[ "$platform" == ios-simulator ]]; then
    # The simulator reads an ad hoc signed app's entitlements from this section, as Xcode links it; without a
    # Keychain access group every Keychain call fails with errSecMissingEntitlement, so sign-in cannot be saved
    entitlements="$scratch_path/simulator.entitlements"
    mkdir -p "$scratch_path"
    cat > "$entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>application-identifier</key><string>SIMULATOR.io.github.anton-abyzov.farstick</string>
<key>keychain-access-groups</key><array><string>SIMULATOR.io.github.anton-abyzov.farstick</string></array>
</dict></plist>
PLIST
    swift_flags+=(-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker "$entitlements")
fi
build=("$swift_command" build --package-path "$project_dir" --scratch-path "$scratch_path" \
    --configuration "$configuration" --triple "$triple" --sdk "$sdk_path" "${swift_flags[@]}")
if (( $# == 0 )); then
    "${build[@]}"
fi
for target in "$@"; do
    "${build[@]}" --target "$target"
done
