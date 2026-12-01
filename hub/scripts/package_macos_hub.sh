#!/usr/bin/env bash
set -euo pipefail

app_path="${1:?usage: package_macos_hub.sh <app-bundle> <installer-dir>}"
installer_dir="${2:?usage: package_macos_hub.sh <app-bundle> <installer-dir>}"
staging_dir="$(mktemp -d "${TMPDIR:-/tmp}/zynko-hub-dmg.XXXXXX")"
keychain_path="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/zynko-hub-signing.keychain-db"
certificate_path="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/zynko-hub-signing.p12"
keychain_created=0

cleanup() {
  if [[ "$keychain_created" == "1" ]]; then
    security delete-keychain "$keychain_path" >/dev/null 2>&1 || true
  fi
  rm -f "$certificate_path"
  rm -rf "$staging_dir"
}
trap cleanup EXIT

mkdir -p "$installer_dir"
if [[ "${MACOS_SIGNING_ENABLED:-}" == "true" ]]; then
  : "${MACOS_SIGNING_CERTIFICATE_BASE64:?missing certificate secret}"
  : "${MACOS_SIGNING_CERTIFICATE_PASSWORD:?missing certificate password secret}"
  : "${MACOS_SIGNING_IDENTITY:?missing signing identity variable}"
  : "${MACOS_KEYCHAIN_PASSWORD:?missing temporary keychain password secret}"
  : "${APPLE_ID:?missing Apple ID secret}"
  : "${APPLE_TEAM_ID:?missing Apple team ID variable}"
  : "${APPLE_APP_SPECIFIC_PASSWORD:?missing app-specific password secret}"

  printf '%s' "$MACOS_SIGNING_CERTIFICATE_BASE64" | base64 --decode > "$certificate_path"
  security create-keychain -p "$MACOS_KEYCHAIN_PASSWORD" "$keychain_path"
  keychain_created=1
  security set-keychain-settings -lut 21600 "$keychain_path"
  security unlock-keychain -p "$MACOS_KEYCHAIN_PASSWORD" "$keychain_path"
  security import "$certificate_path" -k "$keychain_path" \
    -P "$MACOS_SIGNING_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
  security set-key-partition-list -S apple-tool:,apple: -s \
    -k "$MACOS_KEYCHAIN_PASSWORD" "$keychain_path" >/dev/null

  codesign --force --deep --options runtime --timestamp \
    --keychain "$keychain_path" --sign "$MACOS_SIGNING_IDENTITY" "$app_path"
  codesign --verify --deep --strict --verbose=2 "$app_path"
fi

cp -R "$app_path" "$staging_dir/"
ln -s /Applications "$staging_dir/Applications"
package_path="$installer_dir/ZynkoHub-macos-arm64.dmg"
hdiutil create -volname "Zynko Hub" -srcfolder "$staging_dir" \
  -ov -format UDZO "$package_path"

if [[ "${MACOS_SIGNING_ENABLED:-}" == "true" ]]; then
  notary_profile="ZynkoHubNotary"
  xcrun notarytool store-credentials "$notary_profile" \
    --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" \
    --password "$APPLE_APP_SPECIFIC_PASSWORD" --keychain "$keychain_path"
  xcrun notarytool submit "$package_path" --keychain-profile "$notary_profile" \
    --keychain "$keychain_path" --wait
  xcrun stapler staple "$package_path"
  xcrun stapler validate "$package_path"
fi

(cd "$installer_dir" && shasum -a 256 "$(basename "$package_path")" > SHA256SUMS)
