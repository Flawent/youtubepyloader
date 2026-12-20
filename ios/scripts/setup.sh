#!/bin/bash
# Prepares the iOS project on a Mac. Run once (and again to update yt-dlp):
#
#   ios/scripts/setup.sh
#
# 1. Downloads Python for iOS (BeeWare Python-Apple-support, Python 3.14) -> ios/Python.xcframework
# 2. Installs yt-dlp and friends for the phone          -> ios/app_packages.iphoneos / .iphonesimulator
# 3. Generates the Xcode project with XcodeGen            -> ios/YouTubePyLoader.xcodeproj
set -euo pipefail

IOS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$IOS_DIR"

PYTHON_SERIES="3.14"
PACKAGES=(
    "yt-dlp>=2026.12.12"
    "yt-dlp-ejs"                  # YouTube's JavaScript challenge solver (JS part)
    "yt-dlp-apple-webkit-jsi"     # runs that JavaScript in iOS's own WebKit
    "certifi"                     # HTTPS certificates
)

say() { printf '\033[1;35m♡ %s\033[0m\n' "$*"; }

command -v python3 >/dev/null || { echo "python3 is needed (xcode-select --install)"; exit 1; }

# --- 1. Python.xcframework ------------------------------------------------------------
if [ -d Python.xcframework ] && [ "${1:-}" != "--fresh" ]; then
    say "Python.xcframework is already here (run with --fresh to download it again)"
else
    say "Looking for the latest Python $PYTHON_SERIES for iOS..."
    ASSET_URL=$(curl -fsSL "https://api.github.com/repos/beeware/Python-Apple-support/releases?per_page=50" \
        | python3 -c '
import json, sys
series = sys.argv[1]
for release in json.load(sys.stdin):
    if not release["tag_name"].startswith(series + "-") or release.get("draft"):
        continue
    for asset in release["assets"]:
        name = asset["name"]
        if "iOS-support" in name and name.endswith(".tar.gz"):
            print(asset["browser_download_url"])
            sys.exit(0)
sys.exit("No Python " + series + " iOS release found")
' "$PYTHON_SERIES")
    say "Downloading $ASSET_URL"
    TMP=$(mktemp -d)
    trap 'rm -rf "$TMP"' EXIT
    curl -fL --progress-bar -o "$TMP/support.tar.gz" "$ASSET_URL"
    mkdir "$TMP/x"
    tar -xzf "$TMP/support.tar.gz" -C "$TMP/x"
    FOUND=$(find "$TMP/x" -maxdepth 3 -type d -name Python.xcframework | head -1)
    [ -n "$FOUND" ] || { echo "No Python.xcframework in the download"; exit 1; }
    rm -rf Python.xcframework
    mv "$FOUND" Python.xcframework
fi

if [ ! -f Python.xcframework/build/utils.sh ]; then
    echo "WARNING: Python.xcframework/build/utils.sh is missing; the Xcode build step needs it."
    echo "         Use a Python 3.14 (or newer) release of Python-Apple-support."
fi

# --- 2. yt-dlp for the phone ----------------------------------------------------------
# Everything here is pure Python, so the same wheels work on the iPhone and the simulator.
for target in app_packages.iphoneos app_packages.iphonesimulator; do
    say "Installing yt-dlp into $target..."
    rm -rf "$target"
    python3 -m pip install --quiet --disable-pip-version-check \
        --target "$target" --no-deps --only-binary=:all: \
        --python-version "$PYTHON_SERIES" --implementation cp \
        "${PACKAGES[@]}"
    rm -rf "$target/bin" "$target/share"   # command-line script and man pages: not needed in the app
done
python3 - <<'PY'
import pathlib
for target in ("app_packages.iphoneos", "app_packages.iphonesimulator"):
    binaries = [str(p) for p in pathlib.Path(target).rglob("*.so")]
    if binaries:
        print("WARNING: binary modules in", target, "(they need iOS builds):", *binaries, sep="\n  ")
PY

# --- 3. Xcode project -----------------------------------------------------------------
if command -v xcodegen >/dev/null; then
    say "Generating YouTubePyLoader.xcodeproj..."
    xcodegen generate --quiet
    say "Done! Open ios/YouTubePyLoader.xcodeproj in Xcode ^^"
else
    say "Almost done: install XcodeGen (brew install xcodegen) and run this script again UwU"
fi
