#!/usr/bin/env bash
# nix-shell -p xcodegen swiftlint swiftformat xcbeautify --run "unset LD && ./build.sh"

PROJECT="PDFEditor"
APP="Quartzsmith"

xcodebuild \
  -project "$PROJECT.xcodeproj" \
  -scheme "$PROJECT" \
  -configuration Release \
  -destination "platform=macOS" \
  -derivedDataPath ".build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  build | xcbeautify

codesign --force --sign - ".build/DerivedData/Build/Products/Release/$APP.app"
echo "Built .build/DerivedData/Build/Products/Release/$APP.app"

xcodebuild \
  -project "$PROJECT.xcodeproj" \
  -scheme "$PROJECT" \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath ".build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  build | xcbeautify

PAYLOAD=".build/Payload"
rm -rf "$PAYLOAD" ".build/$APP.ipa"
mkdir -p "$PAYLOAD"
cp -R ".build/DerivedData/Build/Products/Release-iphoneos/$APP.app" "$PAYLOAD/"
(cd .build && zip -qry "$APP.ipa" Payload)
rm -rf "$PAYLOAD"
echo "Built .build/$APP.ipa"