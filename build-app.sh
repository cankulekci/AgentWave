#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$ROOT_DIR/.build"
APP_DIR="$BUILD_DIR/CodexWave.app"
APP_EXECUTABLE="$APP_DIR/Contents/MacOS/CodexWave"
HOOK_EXECUTABLE="$APP_DIR/Contents/MacOS/codexwave-hook"
ENTITLEMENTS="$ROOT_DIR/Resources/CodexWave.entitlements"
INFO_PLIST_SOURCE="$ROOT_DIR/Resources/Info.plist"
APP_ICON_SOURCE="$ROOT_DIR/Resources/AppIcon.icns"
DIST_DIR="$ROOT_DIR/dist"

UNIVERSAL=0
INSTALL=0
NOTARIZE=0

usage() {
    cat <<'USAGE'
Usage: ./build-app.sh [--universal] [--install] [--notarize]

  --universal  Build arm64 and x86_64 executables.
  --install    Replace /Applications/CodexWave.app after validation.
  --notarize   Build universal, sign with Developer ID, notarize, staple,
               validate, and create a versioned ZIP plus SHA-256 checksum.

Local builds are ad-hoc signed unless CODEXWAVE_SIGN_IDENTITY is set.
Notarization requires both CODEXWAVE_SIGN_IDENTITY and
CODEXWAVE_NOTARY_PROFILE.
USAGE
}

fail() {
    echo "error: $*" >&2
    exit 1
}

for argument in "$@"; do
    case "$argument" in
        --universal) UNIVERSAL=1 ;;
        --install) INSTALL=1 ;;
        --notarize) NOTARIZE=1 ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            usage >&2
            fail "unknown option: $argument"
            ;;
    esac
done

SIGN_IDENTITY="${CODEXWAVE_SIGN_IDENTITY:-}"
NOTARY_PROFILE="${CODEXWAVE_NOTARY_PROFILE:-}"

if [[ "$NOTARIZE" == 1 ]]; then
    [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]] \
        || fail "--notarize requires CODEXWAVE_SIGN_IDENTITY with a Developer ID Application identity"
    [[ -n "$NOTARY_PROFILE" ]] \
        || fail "--notarize requires CODEXWAVE_NOTARY_PROFILE"
    UNIVERSAL=1
fi

[[ -f "$INFO_PLIST_SOURCE" ]] || fail "missing Resources/Info.plist"
[[ -f "$ENTITLEMENTS" ]] || fail "missing Resources/CodexWave.entitlements"
[[ -f "$APP_ICON_SOURCE" ]] || fail "missing Resources/AppIcon.icns"
/usr/bin/plutil -lint "$INFO_PLIST_SOURCE" "$ENTITLEMENTS" >/dev/null

if [[ "$UNIVERSAL" == 1 ]]; then
    /usr/bin/swift build \
        --package-path "$ROOT_DIR" \
        --configuration release \
        --arch arm64 \
        --build-path "$BUILD_DIR"
    /usr/bin/swift build \
        --package-path "$ROOT_DIR" \
        --configuration release \
        --arch x86_64 \
        --build-path "$BUILD_DIR"

    /usr/bin/lipo -create \
        -output "$BUILD_DIR/CodexWave.universal" \
        "$BUILD_DIR/arm64-apple-macosx/release/CodexWave" \
        "$BUILD_DIR/x86_64-apple-macosx/release/CodexWave"
    /usr/bin/lipo -create \
        -output "$BUILD_DIR/codexwave-hook.universal" \
        "$BUILD_DIR/arm64-apple-macosx/release/codexwave-hook" \
        "$BUILD_DIR/x86_64-apple-macosx/release/codexwave-hook"

    BUILT_APP_EXECUTABLE="$BUILD_DIR/CodexWave.universal"
    BUILT_HOOK_EXECUTABLE="$BUILD_DIR/codexwave-hook.universal"
else
    /usr/bin/swift build \
        --package-path "$ROOT_DIR" \
        --configuration release \
        --build-path "$BUILD_DIR"
    BUILT_APP_EXECUTABLE="$BUILD_DIR/release/CodexWave"
    BUILT_HOOK_EXECUTABLE="$BUILD_DIR/release/codexwave-hook"
    if [[ ! -f "$BUILT_HOOK_EXECUTABLE" ]]; then
        BUILT_HOOK_EXECUTABLE="$BUILD_DIR/release/CodexWaveHook"
    fi
fi

[[ -x "$BUILT_APP_EXECUTABLE" ]] || fail "CodexWave executable was not produced"
[[ -x "$BUILT_HOOK_EXECUTABLE" ]] || fail "codexwave-hook executable was not produced"

case "$APP_DIR" in
    "$BUILD_DIR/CodexWave.app") ;;
    *) fail "refusing to replace unexpected bundle path: $APP_DIR" ;;
esac

/bin/rm -rf "$APP_DIR"
/bin/mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
/usr/bin/install -m 0755 "$BUILT_APP_EXECUTABLE" "$APP_EXECUTABLE"
/usr/bin/install -m 0755 "$BUILT_HOOK_EXECUTABLE" "$HOOK_EXECUTABLE"
/usr/bin/install -m 0644 "$INFO_PLIST_SOURCE" "$APP_DIR/Contents/Info.plist"
/usr/bin/install -m 0644 "$APP_ICON_SOURCE" "$APP_DIR/Contents/Resources/AppIcon.icns"
/usr/bin/printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"

AD_HOC=0
if [[ -z "$SIGN_IDENTITY" || "$SIGN_IDENTITY" == "-" ]]; then
    AD_HOC=1
    /usr/bin/codesign --force --sign - "$HOOK_EXECUTABLE"
    /usr/bin/codesign --force --sign - --entitlements "$ENTITLEMENTS" "$APP_DIR"
else
    /usr/bin/codesign \
        --force \
        --options runtime \
        --timestamp \
        --sign "$SIGN_IDENTITY" \
        "$HOOK_EXECUTABLE"
    /usr/bin/codesign \
        --force \
        --options runtime \
        --timestamp \
        --sign "$SIGN_IDENTITY" \
        --entitlements "$ENTITLEMENTS" \
        "$APP_DIR"
fi

verify_signatures() {
    local bundle="$1"
    /usr/bin/codesign --verify --strict --all-architectures --verbose=2 \
        "$bundle/Contents/MacOS/codexwave-hook"
    /usr/bin/codesign --verify --strict --all-architectures --verbose=2 "$bundle"
}

verify_hardened_signature() {
    local code_path="$1"
    local details
    local timestamp
    details="$(/usr/bin/codesign -dvvv "$code_path" 2>&1)"
    /usr/bin/grep -Eq '^CodeDirectory .*flags=.*runtime' <<<"$details" \
        || fail "hardened runtime is missing from $code_path"
    timestamp="$(/usr/bin/awk -F= '/^Timestamp=/{sub(/^Timestamp=/, ""); print; exit}' <<<"$details")"
    [[ -n "$timestamp" && "$timestamp" != "none" ]] \
        || fail "secure timestamp is missing from $code_path"
}

verify_signatures "$APP_DIR"

if [[ "$AD_HOC" == 0 ]]; then
    verify_hardened_signature "$HOOK_EXECUTABLE"
    verify_hardened_signature "$APP_DIR"
fi

FINAL_ARCHIVE=""
FINAL_CHECKSUM=""

if [[ "$NOTARIZE" == 1 ]]; then
    SIGN_DETAILS="$(/usr/bin/codesign -dvv "$APP_DIR" 2>&1)"
    /usr/bin/grep -q '^Authority=Developer ID Application:' <<<"$SIGN_DETAILS" \
        || fail "--notarize requires a Developer ID Application signature"

    VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")"
    [[ "$VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z.-]*$ ]] \
        || fail "CFBundleShortVersionString is not safe for an archive name"

    NOTARY_UPLOAD="$BUILD_DIR/CodexWave-notary-upload.zip"
    NOTARY_RESULT="$BUILD_DIR/CodexWave-notary-result.json"
    /bin/rm -f "$NOTARY_UPLOAD" "$NOTARY_RESULT"
    /usr/bin/ditto -c -k --keepParent "$APP_DIR" "$NOTARY_UPLOAD"

    if ! /usr/bin/xcrun notarytool submit \
        "$NOTARY_UPLOAD" \
        --wait \
        --keychain-profile "$NOTARY_PROFILE" \
        --output-format json > "$NOTARY_RESULT"; then
        fail "notarytool submission failed; inspect $NOTARY_RESULT"
    fi

    NOTARY_STATUS="$(/usr/bin/plutil -extract status raw -o - "$NOTARY_RESULT" 2>/dev/null || true)"
    [[ "$NOTARY_STATUS" == "Accepted" ]] \
        || fail "notarization status was '${NOTARY_STATUS:-unknown}', not Accepted"

    /usr/bin/xcrun stapler staple "$APP_DIR"
    /usr/bin/xcrun stapler validate "$APP_DIR"
    verify_signatures "$APP_DIR"
    /usr/sbin/spctl --assess --type execute --verbose=2 "$APP_DIR"

    /bin/mkdir -p "$DIST_DIR"
    ARCHIVE_NAME="CodexWave-$VERSION-universal.zip"
    FINAL_ARCHIVE="$DIST_DIR/$ARCHIVE_NAME"
    FINAL_CHECKSUM="$FINAL_ARCHIVE.sha256"
    /bin/rm -f "$FINAL_ARCHIVE" "$FINAL_CHECKSUM"
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$FINAL_ARCHIVE"
    /usr/bin/unzip -tq "$FINAL_ARCHIVE"
    (
        cd "$DIST_DIR"
        /usr/bin/shasum -a 256 "$ARCHIVE_NAME" > "$ARCHIVE_NAME.sha256"
    )
fi

INSTALL_TARGET="/Applications/CodexWave.app"
INSTALL_STAGE_ROOT=""
INSTALL_BACKUP=""

restore_install_on_failure() {
    if [[ -n "$INSTALL_BACKUP" \
        && ( -e "$INSTALL_BACKUP" || -L "$INSTALL_BACKUP" ) \
        && ! -e "$INSTALL_TARGET" \
        && ! -L "$INSTALL_TARGET" ]]; then
        /bin/mv "$INSTALL_BACKUP" "$INSTALL_TARGET"
    fi
    if [[ -n "$INSTALL_STAGE_ROOT" && -d "$INSTALL_STAGE_ROOT" ]]; then
        /bin/rm -rf "$INSTALL_STAGE_ROOT"
    fi
}

if [[ "$INSTALL" == 1 ]]; then
    trap restore_install_on_failure EXIT

    INSTALL_STAGE_ROOT="$(/usr/bin/mktemp -d '/Applications/.CodexWave.install.XXXXXX')"
    INSTALL_STAGE_BUNDLE="$INSTALL_STAGE_ROOT/CodexWave.app"
    INSTALL_BACKUP="/Applications/.CodexWave.backup.$$"
    [[ ! -e "$INSTALL_BACKUP" && ! -L "$INSTALL_BACKUP" ]] \
        || fail "temporary install backup already exists"

    /usr/bin/ditto "$APP_DIR" "$INSTALL_STAGE_BUNDLE"
    verify_signatures "$INSTALL_STAGE_BUNDLE"
    if [[ "$NOTARIZE" == 1 ]]; then
        /usr/bin/xcrun stapler validate "$INSTALL_STAGE_BUNDLE"
        /usr/sbin/spctl --assess --type execute --verbose=2 "$INSTALL_STAGE_BUNDLE"
    fi

    /usr/bin/pkill -x CodexWave >/dev/null 2>&1 || true
    if [[ -e "$INSTALL_TARGET" || -L "$INSTALL_TARGET" ]]; then
        /bin/mv "$INSTALL_TARGET" "$INSTALL_BACKUP"
    fi

    if ! /bin/mv "$INSTALL_STAGE_BUNDLE" "$INSTALL_TARGET"; then
        fail "could not move validated app into /Applications"
    fi

    /bin/rmdir "$INSTALL_STAGE_ROOT"
    INSTALL_STAGE_ROOT=""
    if [[ -e "$INSTALL_BACKUP" || -L "$INSTALL_BACKUP" ]]; then
        /bin/rm -rf "$INSTALL_BACKUP"
    fi
    INSTALL_BACKUP=""
    trap - EXIT
    echo "Installed: $INSTALL_TARGET"
fi

echo "Built: $APP_DIR"
if [[ "$AD_HOC" == 1 ]]; then
    echo "Local ad-hoc signature only. This bundle is not a distributable GitHub release."
elif [[ "$NOTARIZE" == 0 ]]; then
    echo "Signed but not notarized. This bundle is intended for local validation only."
fi
if [[ -n "$FINAL_ARCHIVE" ]]; then
    echo "Release archive: $FINAL_ARCHIVE"
    echo "SHA-256: $FINAL_CHECKSUM"
fi
