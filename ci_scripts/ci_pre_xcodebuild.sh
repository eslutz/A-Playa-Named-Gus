#!/bin/sh
set -eu

if [ "${CI_XCODE_CLOUD:-}" != TRUE ]; then
  exit 0
fi
# Xcode Cloud runs the macOS PR test plan and device archives; simulator builds
# and tests stay local. Check before the test-runner exit so a misconfigured
# workflow cannot execute simulator products.
case "${CI_PRODUCT_PLATFORM:-}:${CI_XCODEBUILD_ACTION:-}" in
  macOS:build|macOS:build-for-testing|macOS:test|macOS:test-without-building|\
  macOS:archive|macOS:analyze|iOS:archive|iOS:analyze|tvOS:archive|tvOS:analyze|\
  xrOS:archive|xrOS:analyze|watchOS:archive|watchOS:analyze)
    ;;
  *)
    printf 'Rejected Cloud platform/action: %s/%s\n' "${CI_PRODUCT_PLATFORM:-<unset>}" "${CI_XCODEBUILD_ACTION:-<unset>}" >&2
    echo "Simulator builds and tests must run locally. Xcode Cloud permits only native macOS builds/tests and known-platform device archives/analysis." >&2
    exit 65
    ;;
esac
# Test runners execute the already-built products in a separate environment.
# Only ci_scripts is guaranteed there; the source checkout and its build-time
# xcconfig may be absent. Architecture enforcement belongs to compilation.
if [ "${CI_XCODEBUILD_ACTION:-}" = test-without-building ]; then
  exit 0
fi

script_dir="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
repository_dir="${CI_PRIMARY_REPOSITORY_PATH:-$(dirname "$script_dir")}"
cd "$repository_dir"
# A shell export here cannot affect Apple's parent xcodebuild invocation.
# The workflow must supply this global configuration before launching any action.
expected_architecture_config="$repository_dir/Config/Architecture.xcconfig"
if [ "${XCODE_XCCONFIG_FILE:-}" != "$expected_architecture_config" ] ||
   [ ! -f "$expected_architecture_config" ]; then
  echo "Apple Silicon enforcement missing: set workflow XCODE_XCCONFIG_FILE to $expected_architecture_config." >&2
  exit 65
fi

# PCC needs a provisioned device archive. Keep ordinary builds on the
# checked-in entitlement files and preserve every existing signed capability.
if [ "${CI_XCODEBUILD_ACTION:-}" = archive ] &&
   [ "$(printf '%s' "${CI_WORKFLOW_ID:-}" | tr '[:upper:]' '[:lower:]')" = "559f9de9-14d5-4b85-a091-8c3598fa346f" ]; then
  case "$CI_PRODUCT_PLATFORM" in
    iOS) pcc_sdk=iphoneos; pcc_entitlements=Gus-iOS ;;
    macOS) pcc_sdk=macosx; pcc_entitlements=Gus ;;
    xrOS) pcc_sdk=xros; pcc_entitlements=Gus-SharePlay ;;
    watchOS) pcc_sdk=watchos; pcc_entitlements= ;;
    tvOS) exit 0 ;;
  esac
  if [ ! -f Config/Local.xcconfig ]; then
    echo "Cloud post-clone signing configuration is missing." >&2
    exit 66
  fi
  mkdir -p build/pcc-signing
  if [ -n "$pcc_entitlements" ]; then
    pcc_file="build/pcc-signing/$pcc_entitlements-PCC.entitlements"
    cp "Config/$pcc_entitlements.entitlements" "$pcc_file"
    /usr/bin/plutil -insert com\\.apple\\.developer\\.private-cloud-compute -bool YES "$pcc_file"
    printf '\nCODE_SIGN_ENTITLEMENTS[sdk=%s*] = %s\n' "$pcc_sdk" "$pcc_file" >> Config/Local.xcconfig
  fi
  if [ "$CI_PRODUCT_PLATFORM" = iOS ] || [ "$CI_PRODUCT_PLATFORM" = watchOS ]; then
    watch_file="build/pcc-signing/Gus-Watch-PCC.entitlements"
    cp Config/GusWidgets.entitlements "$watch_file"
    /usr/bin/plutil -insert com\\.apple\\.developer\\.private-cloud-compute -bool YES "$watch_file"
    printf '\nGUS_WATCH_CODE_SIGN_ENTITLEMENTS = %s\n' "$watch_file" >> Config/Local.xcconfig
    printf 'GUS_PCC_ENTITLED[sdk=watchos*] = YES\n' >> Config/Local.xcconfig
  fi
  if [ "$pcc_sdk" != watchos ]; then
    printf 'GUS_PCC_ENTITLED[sdk=%s*] = YES\n' "$pcc_sdk" >> Config/Local.xcconfig
  fi
  exit 0
fi

# Cloud builds unit hosts ad hoc. Preserve sandbox/network permissions.
if [ "${CI_PRODUCT_PLATFORM:-}" != macOS ] ||
   [ "${CI_XCODEBUILD_ACTION:-}" != build-for-testing ]; then
  exit 0
fi
test_entitlements="$script_dir/gus-macos-unit.entitlements"
/usr/bin/plutil -lint "$test_entitlements"
if [ ! -f Config/Local.xcconfig ]; then
  echo "Cloud post-clone signing configuration is missing." >&2
  exit 66
fi
printf '\nCODE_SIGN_ENTITLEMENTS[sdk=macosx*] = %s\n' "$test_entitlements" >> Config/Local.xcconfig
printf 'GUS_WIDGET_MAC_ENTITLEMENTS = %s/gus-widget-macos-unit.entitlements\n' "$script_dir" >> Config/Local.xcconfig
