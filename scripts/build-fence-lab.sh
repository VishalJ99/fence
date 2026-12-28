#!/bin/bash
# Local Developer ID build for the isolated test Mac. Never notarize or publish.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
lab=/Volumes/MacMiniStorage/FenceLab
[[ $HOME == /Users/dross && -d $lab/build ]] || { echo "Run on the Fence mini." >&2; exit 1; }
version=${1:?Pass the candidate version and build number}
number=${2:?Pass a build number newer than the installed release}
release="$lab/images/shipping/Fence.app"
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $number =~ ^[1-9][0-9]*$ ]]
codesign --verify --deep --strict -R='identifier "org.eyebeam.Fence" and anchor apple generic and certificate leaf[subject.OU] = L5YX8CH3F5' "$release"
(( number > $(plutil -extract CFBundleVersion raw "$release/Contents/Info.plist") ))
codesign -d --entitlements - --xml "$release" > "$lab/build/app.entitlements"

printf '#define SELFCONTROL_VERSION_STRING @"%s"\n' "$version" > version-header.h
derived="$lab/build/DerivedData"
app="$derived/Build/Products/Release/Fence.app"
xcodebuild -workspace SelfControl.xcworkspace -scheme SelfControl -configuration Release \
  -derivedDataPath "$derived" -destination 'platform=macOS,arch=arm64' -jobs 4 CODE_SIGNING_ALLOWED=NO \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$number" SENTRY_DSN= build \
  > "$lab/logs/xcode.log" 2>&1 || { echo "See $lab/logs/xcode.log" >&2; exit 1; }
[[ $(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist") == "$number" ]]

# Unlock only while signing. Only the public profile travels with the app.
source "$HOME/.private/fence-release/release.env"
chain=$FENCE_RELEASE_KEYCHAIN_PATH
cp "$FENCE_RELEASE_PROFILE_PATH" "$app/Contents/embedded.provisionprofile"
chmod -R a+rX "$app"
trap 'security lock-keychain "$chain"' EXIT
xcrun swift scripts/unlock-release-keychain.swift "$chain" "$FENCE_RELEASE_KEYCHAIN_PASSWORD_FILE"
sign() {
  codesign --force --sign "$FENCE_DEVELOPER_ID_SHA1" --keychain "$chain" \
    --options runtime,library,hard,kill --timestamp=none "$@"
}
sparkle="$app/Contents/Frameworks/Sparkle.framework"
for item in "$sparkle"/Versions/Current/{XPCServices/*.xpc,Updater.app,Autoupdate} "$sparkle" \
    "$app"/Contents/{Library/LaunchServices/org.eyebeam.selfcontrold,MacOS/*}; do
  if [[ ! -L $item ]]; then sign "$item"; fi
done
sign --entitlements "$lab/build/app.entitlements" "$app"
security lock-keychain "$chain"
trap - EXIT
codesign --verify --deep --strict --verbose=1 "$app"
ditto -c -k --keepParent "$app" "$lab/images/candidate.zip"
git rev-parse HEAD
shasum -a 256 "$lab/images/candidate.zip"
