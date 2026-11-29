#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h:h}"
mkdir -p .build/native .build/helpers dist
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
brand=$(/usr/libexec/PlistBuddy -c "Print :CFBundleName" macos/Info.plist)
helper="${brand}Service"
app="$stage/volume/$brand.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
target_arch=$(uname -m)
compile=(swiftc -swift-version 5 -O -target "${target_arch}-apple-macos14.0" -module-cache-path "$PWD/.build/swift-cache")
"${compile[@]}" macos/*.swift -o "$app/Contents/MacOS/$brand"
"${compile[@]}" scripts/Icon.swift -o .build/native/MakeIcon
.build/native/MakeIcon "$stage/$brand.iconset"
iconutil -c icns "$stage/$brand.iconset" -o "$app/Contents/Resources/$brand.icns"
pack_python=${WORKROOM_BUILD_PYTHON:-"$PWD/.build/packenv/bin/python"}
export PYINSTALLER_CONFIG_DIR="$PWD/.build/pyinstaller-cache"
"$pack_python" -m PyInstaller --noconfirm --onedir --name "$helper" --distpath .build/helpers/standalone --workpath .build/freeze --specpath .build/spec --add-data "$PWD/examples/ticket-review:examples/ticket-review" --add-data "$PWD/examples/ticket-review-en:examples/ticket-review-en" app.py > .build/freeze.log 2>&1
runtime=".build/helpers/standalone/$helper"
cp "$runtime/$helper" "$app/Contents/Helpers/"
ditto "$runtime/_internal" "$app/Contents/Resources/ServiceRuntime"
ln -s ../Resources/ServiceRuntime "$app/Contents/Helpers/_internal"
cp macos/Info.plist "$app/Contents/"
cp -R macos/Assets/. "$app/Contents/Resources/"
"$pack_python" scripts/sample_record.py build "$app/Contents/Resources/ReviewExample"
"$pack_python" scripts/sample_record.py build "$app/Contents/Resources/ReviewExample-en" --language en
plutil -lint "$app/Contents/Info.plist"
sign_id=${WORKROOM_SIGN_ID:--}
codesign --force --sign "$sign_id" --timestamp=none "$app/Contents/Helpers/$helper"
codesign --force --sign "$sign_id" --timestamp=none "$app"
codesign --verify --deep --strict "$app"
ln -s /Applications "$stage/volume/Applications"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "$brand" -srcfolder "$stage/volume" "$stage/$brand.dmg"
hdiutil verify -quiet "$stage/$brand.dmg"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" macos/Info.plist)
disk_image="dist/$brand-${version}-${target_arch}.dmg"
mv -f "$stage/$brand.dmg" "$disk_image"
setopt numericglobsort
installers=(dist/"$brand"-<->.<->.<->-"$target_arch".dmg(N.))
if (( ${#installers} > 1 )); then
    disk_image=${installers[-1]}
    for previous in "${installers[@]}"; do
        if [[ "$previous" != "$disk_image" ]]; then rm -- "$previous"; fi
    done
fi
for previous in dist/Wrenhall-<->.<->.<->-"$target_arch".dmg(N.); do
    rm -- "$previous"
done
echo "$PWD/$disk_image"
