#!/bin/sh
set -eu

if [ "${CI_XCODE_CLOUD:-}" != TRUE ]; then
  exit 0
fi
# Xcode Cloud serves the two manual TestFlight archive workflows.
case "${CI_PRODUCT_PLATFORM:-}:${CI_XCODEBUILD_ACTION:-}" in
  macOS:archive|iOS:archive|tvOS:archive|xrOS:archive|watchOS:archive) ;;
  *)
    printf 'Rejected Cloud platform/action: %s/%s\n' "${CI_PRODUCT_PLATFORM:-<unset>}" "${CI_XCODEBUILD_ACTION:-<unset>}" >&2
    echo "Xcode Cloud permits only native distribution archives. Run PR unit tests in GitHub Actions." >&2
    exit 65
    ;;
esac

script_dir="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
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

. "$script_dir/gus_distribution_workflow.sh"
if ! is_gus_distribution_workflow; then
  echo "Xcode Cloud archives must use a Gus distribution workflow." >&2
  exit 65
fi

# PCC needs a provisioned device archive. Preserve existing signed capabilities.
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
