#!/bin/zsh
# Tests that Radian can update itself with tweaks in it, and that they're in the new one. The app is a stand-in
# with a key of its own, because only Radian's developer can sign its updates. Its Sparkle, which does the
# installing, is Radian's. Run by make test, since it needs Radian.
set -uo pipefail
cd "${0:A:h}/.."
radian=${RADIAN:-/Applications/Radian.app}
# Not in a temporary folder: macOS has two names for those, and Sparkle then doesn't recognize the open app.
work=$PWD/build/update.$$; mkdir -p $work; domain=com.radiantweaks.test.$$
trap 'pkill -f "/${work:t}/"; kill $server 2>/dev/null; defaults delete $domain 2>/dev/null; rm -rf "$work" ~/Library/Preferences/$domain.plist' EXIT
export RADIANPATCH_HOME=$work/home RADIANPATCH_APP=$work/Radian.app RADIANPATCH_REQUIREMENT='identifier "studio.lustral.browser"' RADIANPATCH_ANSWERS=$domain RADIANTWEAKS_DOMAIN=$domain REPORT=$work/report
failed=0
ok() { if eval "$2"; then echo "✓ $1"; else echo "✗ $1"; failed=1; cat $REPORT $RADIANPATCH_HOME/radianpatch.log 2>/dev/null; fi }

cat >$work/sign.swift <<'S'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey(), file = CommandLine.arguments[1]
if CommandLine.arguments.count == 2 { print(key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString()) }
else { print(try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: CommandLine.arguments[2])!).signature(for: Data(contentsOf: URL(filePath: file))).base64EncodedString()) }
S
swiftc -o $work/sign $work/sign.swift || exit 1
read private public <<<$($work/sign new)

# make_app <folder> <version> <build>
make_app() {
  mkdir -p $1/Contents/{MacOS,Frameworks}
  cp -cR $radian/Contents/Frameworks/Sparkle.framework $1/Contents/Frameworks
  local b=$1/Contents/Frameworks/Sparkle.framework/Versions/B
  # The original, in case your Radian has tweaks in it.
  local original=~/Library/Application\ Support/RadianTweaks/pristine/$(defaults read $radian/Contents/Info CFBundleShortVersionString)-$(defaults read $radian/Contents/Info CFBundleVersion)
  [[ -d $original ]] && { rm -rf $b; cp -cR $original $b; }
  # Its installer only talks to apps from the same developer, if it has one.
  for part in $b/Autoupdate $b/Updater.app $b; do codesign -fs - $part 2>/dev/null; done
  echo '{"CFBundleIdentifier":"studio.lustral.browser","CFBundleExecutable":"Radian","CFBundlePackageType":"APPL","CFBundleShortVersionString":"'$2'","CFBundleVersion":"'$3'","LSUIElement":true,"SUPublicEDKey":"'$public'","SUDefaultsDomain":"'$domain'","SUEnableAutomaticChecks":false,"NSAppTransportSecurity":{"NSAllowsLocalNetworking":true}}' | plutil -convert xml1 -o $1/Contents/Info.plist -
  cp $work/Radian $1/Contents/MacOS/Radian; codesign -fs - $1 2>/dev/null
}
clang -target arm64-apple-macos27.0 -fobjc-arc -w -framework AppKit -framework Security -F $radian/Contents/Frameworks -framework Sparkle -Wl,-rpath,@executable_path/../Frameworks -o $work/Radian tests/update.m || exit 1
mkdir -p $work/www $work/new $RADIANPATCH_HOME/bin
make_app $work/new/Radian.app 2.0 20
tar -C $work/new -cf $work/www/Radian.tar Radian.app
python3 -I -u -m http.server 0 --bind 127.0.0.1 --directory $work/www >$work/port 2>&1 & server=$!
for _ in {1..40}; do port=$(grep -oE 'port [0-9]+' $work/port | cut -c6-); [[ -n $port ]] && break; sleep 0.1; done
export FEED=http://localhost:$port/feed.xml
cat >$work/www/feed.xml <<X
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><sparkle:version>20</sparkle:version><sparkle:shortVersionString>2.0</sparkle:shortVersionString><enclosure url="http://localhost:$port/Radian.tar" length="$(stat -f%z $work/www/Radian.tar)" type="application/octet-stream" sparkle:edSignature="$($work/sign $work/www/Radian.tar $private)"/></item></channel></rss>
X
cp build/RadianTweaks.dylib build/patches.json $RADIANPATCH_HOME; cp build/radianpatch $RADIANPATCH_HOME/bin

value() { build/radianpatch status | plutil -extract $1 raw -o - -; }
# Opens 1.0 with tweaks in it, and waits until radianpatch is done with 2.0.
update() {
  rm -rf $RADIANPATCH_APP $REPORT $RADIANPATCH_HOME/{pristine,radianpatch.log}
  make_app $RADIANPATCH_APP 1.0 10; build/radianpatch install >/dev/null
  $RADIANPATCH_APP/Contents/MacOS/Radian >/dev/null 2>&1 & disown
  for _ in {1..60}; do grep -qE "is now 2.0|didn't open" $RADIANPATCH_HOME/radianpatch.log 2>/dev/null && break; sleep 0.25; done
  sleep 1.5
}

update
ok "Radian doesn't mind its tweaks" 'grep -qx "1.0 opened with tweaks, unchanged" $REPORT'
ok "it updates itself, and opens again once, with tweaks" '[[ $(tail -n +2 $REPORT) == "2.0 opened with tweaks, unchanged" && $(value radian) == "2.0 (20)" && $(value open) == true ]]'
pkill -f "/${work:t}/Radian.app/"; sleep 0.5
LATER=1 update
ok "an update installed on quitting gets them too, and Radian stays closed" '[[ $(wc -l <$REPORT) -eq 1 && $(value radian) == "2.0 (20)" && $(value patched) == true && $(value open) == false ]]'
REFUSED=1 update
ok "if the new Radian doesn't open with tweaks, the original does" '[[ $(tail -n +2 $REPORT) == "2.0 opened without tweaks, "* && $(value patched) == false && $(value open) == true ]]'
exit $failed
