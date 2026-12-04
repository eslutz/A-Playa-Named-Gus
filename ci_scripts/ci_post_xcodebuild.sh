#!/bin/sh
set -eu

if [ "${CI_XCODE_CLOUD:-}" != TRUE ] || [ "${CI_XCODEBUILD_EXIT_CODE:-}" != 0 ]; then
  exit 0
fi

if [ "${CI_PRODUCT_PLATFORM:-}" = macOS ] && [ "${CI_XCODEBUILD_ACTION:-}" = build-for-testing ]; then
  results=$(xcrun xcresulttool get build-results --path "${CI_RESULT_BUNDLE_PATH:?Missing test build result}" --format json)
  for metric in errorCount warningCount analyzerWarningCount; do
    count=$(printf '%s' "$results" | /usr/bin/plutil -extract "$metric" raw -expect integer -o - -)
    if [ "$count" -ne 0 ]; then
      printf 'The macOS test build reported %s=%s.\n%s\n' "$metric" "$count" "$results" >&2
      exit 65
    fi
  done

  set -- "${CI_DERIVED_DATA_PATH:?Missing derived data}"/Build/Products/*/'A Playa Named Gus.app'
  if [ "$#" -ne 1 ] || [ ! -d "$1" ]; then
    echo "Expected one macOS test host app in the build products." >&2
    exit 65
  fi
  app=$1
  executable=$(/usr/bin/plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")
  test -x "$app/Contents/MacOS/$executable"
  find "$app/Contents" -path '*/MacOS/*' -type f -perm -u+x -exec /bin/sh -ec '
    for binary do
      archs=$(/usr/bin/lipo -archs "$binary")
      if [ "$archs" != arm64 ]; then
        printf "%s contains %s instead of arm64 only.\n" "$binary" "$archs" >&2
        exit 65
      fi
    done
  ' sh {} +
  echo "Verified the macOS test build had no recorded diagnostics and the app executables are arm64-only."
  exit 0
fi

if [ "${CI_XCODEBUILD_ACTION:-}" != archive ] ||
   [ "$(printf '%s' "${CI_WORKFLOW_ID:-}" | tr '[:upper:]' '[:lower:]')" != "559f9de9-14d5-4b85-a091-8c3598fa346f" ]; then
  exit 0
fi

case "${CI_PRODUCT_PLATFORM:-}" in
  iOS|macOS|xrOS|watchOS) ;;
  *) exit 0 ;;
esac

export_dir="${CI_APP_STORE_SIGNED_APP_PATH:?Missing signed TestFlight export}"
evidence=$(mktemp -d)
trap 'rm -rf "$evidence"' EXIT
if [ "$CI_PRODUCT_PLATFORM" = macOS ]; then
  set -- "$export_dir"/*.pkg
  if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
    echo "Expected one macOS installer in the signed TestFlight export." >&2
    exit 65
  fi
  /usr/sbin/pkgutil --expand-full "$1" "$evidence/expanded"
  set -- "$evidence"/expanded/*.pkg/Payload/*.app
else
  set -- "$export_dir"/*.ipa
  if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
    echo "Expected one IPA in the signed TestFlight export." >&2
    exit 65
  fi
  /usr/bin/ditto -x -k "$1" "$evidence/expanded"
  set -- "$evidence"/expanded/Payload/*.app
fi
if [ "$#" -ne 1 ] || [ ! -d "$1" ]; then
  echo "Expected one app bundle in the signed TestFlight export." >&2
  exit 65
fi
app=$1
pcc_key='com\.apple\.developer\.private-cloud-compute'

verify_pcc() {
  bundle=$1
  info=$2
  profile=$3
  identifier=$4
  if [ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$info")" != "$identifier" ] ||
     [ "$(/usr/bin/plutil -extract GusPrivateCloudComputeEntitled raw "$info")" != YES ]; then
    echo "PCC bundle or runtime configuration mismatch for $identifier." >&2
    exit 65
  fi
  /usr/bin/codesign --verify --strict -R='entitlement["com.apple.developer.private-cloud-compute"] exists' "$bundle"
  /usr/bin/security cms -D -i "$profile" -o "$evidence/profile.plist"
  if [ "$(/usr/bin/plutil -extract "Entitlements.$pcc_key" raw "$evidence/profile.plist")" != true ]; then
    echo "PCC is missing from the provisioning profile for $identifier." >&2
    exit 65
  fi
  echo "Verified signed PCC entitlement and provisioning profile for $identifier."
}

case "$CI_PRODUCT_PLATFORM" in
  macOS) verify_pcc "$app" "$app/Contents/Info.plist" "$app/Contents/embedded.provisionprofile" dev.ericslutz.gus ;;
  watchOS) verify_pcc "$app" "$app/Info.plist" "$app/embedded.mobileprovision" dev.ericslutz.gus.watchkitapp ;;
  iOS|xrOS) verify_pcc "$app" "$app/Info.plist" "$app/embedded.mobileprovision" dev.ericslutz.gus ;;
esac
if [ "$CI_PRODUCT_PLATFORM" = iOS ]; then
  /usr/bin/codesign -d --xml --entitlements - "$app" > "$evidence/app-entitlements.plist" 2>/dev/null
  for key in 'com\.apple\.developer\.carplay-audio' 'com\.apple\.developer\.siri'; do
    if [ "$(/usr/bin/plutil -extract "$key" raw "$evidence/app-entitlements.plist")" != true ] ||
       [ "$(/usr/bin/plutil -extract "Entitlements.$key" raw "$evidence/profile.plist")" != true ]; then
      echo "The iOS TestFlight export is missing a required CarPlay or Siri entitlement." >&2
      exit 65
    fi
  done
  echo "Verified signed CarPlay and Siri entitlements and provisioning profile for the iOS app."
  watch="$app/Watch/GusWatch.app"
  verify_pcc "$watch" "$watch/Info.plist" "$watch/embedded.mobileprovision" dev.ericslutz.gus.watchkitapp
fi
