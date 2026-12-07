#!/bin/sh
# Builds AltTab.app and installs it to ~/Applications.
# Ad-hoc signing (the default) means Accessibility must be granted again after each rebuild;
# set SIGN_IDENTITY to a stable (e.g. self-signed) certificate name to avoid that.
set -e
cd "$(dirname "$0")/.."
swift build -c release
APP=build/AltTab.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/AltTab "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
mkdir -p "$APP/Contents/Resources"
cp AppIcon.icns "$APP/Contents/Resources/"
# Icons/ is optional and git-ignored: your own icon overrides, named <bundle id>.png
if [ -d Icons ]; then cp -R Icons "$APP/Contents/Resources/"; fi
codesign --force -s "${SIGN_IDENTITY:--}" "$APP"
mkdir -p ~/Applications
rm -rf ~/Applications/AltTab.app
cp -R "$APP" ~/Applications/
echo "Installed ~/Applications/AltTab.app"
