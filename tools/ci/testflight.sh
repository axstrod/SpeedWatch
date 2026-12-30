#!/bin/bash
# Archives CurveCrew with Xcode 26, signs it through Apple's cloud signing and
# uploads it to TestFlight. Used by GitHub Actions and Codemagic.
#   tools/ci/testflight.sh archive   build only, no Apple account needed
#   tools/ci/testflight.sh upload    sign and upload the archive
# upload needs ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (Admin key) and APPLE_TEAM_ID.
set -euo pipefail
WORK="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
ARCHIVE="$WORK/app.xcarchive"

# Stops unless the app carries the entitlement that lets curvecrew.com links open it.
has_links() {
  local e
  e="$(codesign -d --entitlements - --xml "$1" 2>/dev/null || true)"
  case "$e" in
    *applinks:curvecrew.com*) echo "entitlement applinks:curvecrew.com is in $(basename "$1")" ;;
    *) echo "::error::$(basename "$1") has no curvecrew.com link entitlement"; exit 1 ;;
  esac
}

case "${1:-}" in
archive)
  xcodebuild -version
  # Date-based, so builds from either service never clash and always go up.
  BUILD="$(date -u +%Y%m%d).$((10#$(date -u +%H%M)))"
  echo "Build number $BUILD"
  # The App Store app is com.axstrod.CurveCrew. The project default stays
  # com.axstrod.SpeedWatch so sideloaded copies keep updating in place.
  xcodebuild archive -project SpeedWatch.xcodeproj -scheme SpeedWatch -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
    APP_BUNDLE_ID=com.axstrod.CurveCrew CURRENT_PROJECT_VERSION="$BUILD" ${CRASH_REPORT:+"SWIFT_ACTIVE_COMPILATION_CONDITIONS=CRASH_REPORT"} \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    > archive.log 2>&1 || true
  if ! grep -q "ARCHIVE SUCCEEDED" archive.log; then
    grep -E "error:" archive.log | sort -u | head -20 | sed 's/^/::error title=Archive::/' || true
    tail -60 archive.log
    exit 1
  fi
  APP=$(ls -d "$ARCHIVE"/Products/Applications/*.app)
  for k in CFBundleIdentifier CFBundleDisplayName CFBundleShortVersionString CFBundleVersion DTSDKName; do
    echo "$k = $(/usr/libexec/PlistBuddy -c "Print :$k" "$APP/Info.plist")"
  done
  ls "$APP/PlugIns"
  # The archive is unsigned, so it carries no entitlements. Sign it with no
  # identity, inside out: the export step reads the entitlements from here and
  # signs again with Apple's certificate. Associated Domains (links to
  # curvecrew.com/join open the app) must be on for the App ID first:
  # tools/ops/run.sh asc-associated-domains
  find "$APP" -depth \( -name '*.framework' -o -name '*.dylib' -o -name '*.appex' -o -name '*.app' \) ! -path "$APP" -print0 |
    while IFS= read -r -d '' f; do codesign --force --sign - "$f"; done
  codesign --force --sign - --entitlements tools/ci/AppStore.entitlements "$APP"
  has_links "$APP"
  [ -z "${CRASH_REPORT:-}" ] || ditto -c -k --keepParent "$ARCHIVE/dSYMs/SpeedWatch.app.dSYM" SpeedWatch.dSYM.zip
  ;;
upload)
  for v in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8 APPLE_TEAM_ID; do
    [ -n "${!v:-}" ] || { echo "::error::Missing secret $v"; exit 1; }
  done
  KEY="$WORK/AuthKey.p8"
  trap 'rm -f "$KEY"' EXIT
  # Rebuild the key file, in case pasting lost its line breaks.
  (umask 077; printf '%s' "$ASC_KEY_P8" | python3 -c '
import re, sys
body = re.sub(r"-----(BEGIN|END) PRIVATE KEY-----|\\n|\s", "", sys.stdin.read())
lines = [body[i:i + 64] for i in range(0, len(body), 64)]
print("\n".join(["-----BEGIN PRIVATE KEY-----", *lines, "-----END PRIVATE KEY-----"]))
' > "$KEY")
  openssl pkey -in "$KEY" -noout 2>/dev/null || { echo "::error::ASC_KEY_P8 is not a valid key file"; exit 1; }
  options() { cat > "$WORK/export-$1.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$1</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$(echo "$APPLE_TEAM_ID" | tr -d '[:space:]')</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
</dict></plist>
PLIST
  }
  export_app() {
    options "$1"
    rm -rf "$WORK/$1"
    xcodebuild -exportArchive -archivePath "$ARCHIVE" \
    -exportOptionsPlist "$WORK/export-$1.plist" -exportPath "$WORK/$1" \
    -allowProvisioningUpdates -authenticationKeyPath "$KEY" \
    -authenticationKeyID "$(echo "$ASC_KEY_ID" | tr -d '[:space:]')" \
    -authenticationKeyIssuerID "$(echo "$ASC_ISSUER_ID" | tr -d '[:space:]')"
  }
  # Apple's signature must keep the link entitlement: sign to a file, look, then upload.
  export_app export
  rm -rf "$WORK/ipa"; mkdir "$WORK/ipa"
  ditto -x -k "$(ls "$WORK"/export/*.ipa | head -1)" "$WORK/ipa"
  has_links "$(ls -d "$WORK"/ipa/Payload/*.app)"
  export_app upload
  ;;
*) echo "usage: $0 archive|upload"; exit 2 ;;
esac
