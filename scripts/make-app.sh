#!/bin/sh
# Builds FastSwitcher.app and installs it to ~/Applications.
# Ad-hoc signing (the default) means Accessibility must be granted again after each rebuild;
# set SIGN_IDENTITY to a stable (e.g. self-signed) certificate name to avoid that.
set -e
cd "$(dirname "$0")/.."
swift build -c release
APP=build/FastSwitcher.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/FastSwitcher "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
codesign --force -s "${SIGN_IDENTITY:--}" "$APP"
mkdir -p ~/Applications
rm -rf ~/Applications/FastSwitcher.app
cp -R "$APP" ~/Applications/
echo "Installed ~/Applications/FastSwitcher.app"
