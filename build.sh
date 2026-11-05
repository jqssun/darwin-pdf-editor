#!/usr/bin/env bash
# nix-shell -p xcodegen swiftlint swiftformat xcbeautify --run "unset LD && ./build.sh"

PROJECT="PDFEditor"
APP="PDF Editor.app"
DESTINATION="platform=macOS"
DERIVED=".build/DerivedData"

xcodebuild \
  -project "$PROJECT.xcodeproj" \
  -scheme "$PROJECT" \
  -configuration Release \
  -destination "$DESTINATION" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  build | xcbeautify

codesign --force --sign - "$DERIVED/Build/Products/Release/$APP"
echo "Built $DERIVED/Build/Products/Release/$APP"

xcodebuild \
  -project "$PROJECT.xcodeproj" \
  -scheme "$PROJECT" \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  build | xcbeautify

PAYLOAD=".build/Payload"
rm -rf "$PAYLOAD" ".build/$PROJECT.ipa"
mkdir -p "$PAYLOAD"
cp -R "$DERIVED/Build/Products/Release-iphoneos/$APP" "$PAYLOAD/"
(cd .build && zip -qry "$PROJECT.ipa" Payload)
rm -rf "$PAYLOAD"
echo "Built .build/$PROJECT.ipa"