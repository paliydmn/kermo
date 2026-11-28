#!/bin/zsh
# Builds a universal app and a DMG suitable for copying to another Mac.
set -e
cd "${0:A:h}"

# A release is built from its tag (CHANGELOG.md: commit, tag, then this): nothing uncommitted, HEAD tagged as build.sh's
# version. DFM_ADHOC=1, a build that isn't a release, skips it.
if [[ ${DFM_ADHOC:-0} != 1 ]]; then
  WANT=v$(sed -n 's|.*<key>CFBundleShortVersionString</key><string>\([^<]*\)</string>.*|\1|p' build.sh)
  git diff --quiet HEAD || { echo "package.sh: uncommitted changes. Commit them, tag $WANT, then package — or, for a build that isn't a release, DFM_ADHOC=1 ./package.sh." >&2; exit 1; }
  [[ -z $(git ls-files --others --exclude-standard Sources) ]] || { echo "package.sh: files in Sources/ that git doesn't track:" >&2; git ls-files --others --exclude-standard Sources >&2; exit 1; }
  git tag --points-at HEAD | grep -qxF "$WANT" || { echo "package.sh: HEAD isn't tagged $WANT (build.sh's version). Tag it, then package — or, for a build that isn't a release, DFM_ADHOC=1 ./package.sh." >&2; exit 1; }
fi

DFM_UNIVERSAL=1 DFM_DISTRIBUTION=1 ./build.sh

APP=build/Kermo.app
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $APP/Contents/Info.plist)
DMG=dist/Kermo-${VERSION}-universal.dmg
PKG=dist/Kermo-${VERSION}-universal.pkg
ZIP=dist/Kermo-${VERSION}-universal.zip
DSYM=dist/symbols/Kermo-${VERSION}-universal.dSYM.zip   # its own folder: no glob over dist/ attaches it to a release
STAGE=$(mktemp -d)
SYMS=$(mktemp -d)
PLIST=$(mktemp)
trap 'rm -rf $STAGE $SYMS $PLIST' EXIT

mkdir -p dist/symbols
rm -f $DMG $DMG.sha256 $PKG $PKG.sha256 $ZIP $DSYM dist/latest.json   # latest.json: tools/release-notes.py, after this
ditto --noextattr --noacl $APP $STAGE/Kermo.app
# The symbol table was 40% of the binary, with this Mac's paths in it, and nothing at run time reads it: it goes, and
# the names stay in a dSYM for reading a crash report (atos -o … -l …). That has the paths too: kept here, never
# attached to a release. build/Kermo.app keeps its symbols.
BIN=$STAGE/Kermo.app/Contents/MacOS/Kermo
cp -R .build/Kermo-universal-x86_64.dSYM $SYMS/Kermo.dSYM   # the later copy: what else is in it is this run's for both
lipo -create -output $SYMS/Kermo.dSYM/Contents/Resources/DWARF/DFileManager .build/Kermo-universal-{arm64,x86_64}.dSYM/Contents/Resources/DWARF/DFileManager
codesign --remove-signature $STAGE/Kermo.app   # build.sh's: strip would warn that it breaks it; signed anew below
strip -rSTx $BIN
uuids() { dwarfdump --uuid $1 | awk '{print $2, $3}' | sort }
[[ -n $(uuids $BIN) && $(uuids $BIN) == $(uuids $SYMS/Kermo.dSYM) ]] || { echo "package.sh: the dSYM isn't this binary's: \`dwarfdump --uuid\` of the two doesn't match." >&2; exit 1; }
ditto -c -k --norsrc --noextattr --keepParent $SYMS/Kermo.dSYM $DSYM
# One certificate for every release: macOS keeps Full Disk Access and other grants across updates (ad hoc, each
# build is a new app to it). Not notarized all the same: the first launch still needs Open Anyway.
ID="Kermo Release Signing"
if [[ ${DFM_ADHOC:-0} != 1 ]] && security find-identity -p codesigning | grep -q "\"$ID\""; then
  codesign --force --options runtime --sign "$ID" $STAGE/Kermo.app
elif [[ ${DFM_ADHOC:-0} == 1 ]]; then
  codesign --force --options runtime --sign - $STAGE/Kermo.app
else
  echo "No “$ID” in the keychain: restore it from its backup, or for a build that isn't a release run DFM_ADHOC=1 ./package.sh" >&2
  exit 1
fi
# What Install and Relaunch downloads: an update needn't mount a disk image (that asks for a password).
ditto -c -k --keepParent $STAGE/Kermo.app $ZIP
# Not relocatable: Installer would otherwise update whatever copy of Kermo it finds (an old one in Downloads, a build
# folder) instead of putting it in Applications. $STAGE holds only Kermo.app at this point.
pkgbuild --quiet --analyze --root $STAGE $PLIST
plutil -replace 0.BundleIsRelocatable -bool NO $PLIST
pkgbuild --quiet --root $STAGE --component-plist $PLIST --identifier com.dmn.dfilemanager --version $VERSION --install-location /Applications $PKG
ln -s /Applications $STAGE/Applications
cat > $STAGE/INSTALL.txt <<'EOF'
Kermo requires macOS 14 or later.

1. Drag Kermo.app to the Applications shortcut.
2. Open Kermo from Applications. macOS blocks the first launch because this build is not notarized by Apple.
3. macOS 15 or later: open System Settings > Privacy & Security, click Open Anyway next to Kermo, and confirm.
   macOS 14: Control-click Kermo in Applications, choose Open, and confirm.

This is only required on the first launch.
EOF

hdiutil create -quiet -volname Kermo -srcfolder $STAGE -ov -format UDZO $DMG
hdiutil verify $DMG >/dev/null
# Bare names, so `shasum -c` works in the folder the files were downloaded to.
(cd dist && shasum -a 256 ${PKG:t} > ${PKG:t}.sha256 && shasum -a 256 ${DMG:t} > ${DMG:t}.sha256)

echo "→ $PKG"
echo "→ $DMG"
echo "→ $ZIP"
echo "→ $DSYM (keep it; not for the release)"