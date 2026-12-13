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
SPARKLE_SOURCE="$BUILD_DIR/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
DIST_DIR="$ROOT_DIR/dist"

UNIVERSAL=0
INSTALL=0
CREATE_DMG=0
NOTARIZE=0

usage() {
    cat <<'USAGE'
Usage: ./build-app.sh [--universal] [--install] [--dmg] [--notarize]

  --universal  Build arm64 and x86_64 executables.
  --install    Replace /Applications/CodexWave.app after validation.
  --dmg        Build a universal, local-only DMG under .build for packaging tests.
  --notarize   Build universal, sign with Developer ID, create and notarize the
               outermost DMG, staple it, and write release assets under dist.

Local builds are ad-hoc signed unless CODEXWAVE_SIGN_IDENTITY is set.
Notarization requires both CODEXWAVE_SIGN_IDENTITY and
CODEXWAVE_NOTARY_PROFILE. CODEXWAVE_NOTARY_KEYCHAIN is optional.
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
        --dmg) CREATE_DMG=1 ;;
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
NOTARY_KEYCHAIN="${CODEXWAVE_NOTARY_KEYCHAIN:-}"

if [[ "$CREATE_DMG" == 1 ]]; then
    UNIVERSAL=1
fi

if [[ "$NOTARIZE" == 1 ]]; then
    [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]] \
        || fail "--notarize requires CODEXWAVE_SIGN_IDENTITY with a Developer ID Application identity"
    [[ -n "$NOTARY_PROFILE" ]] \
        || fail "--notarize requires CODEXWAVE_NOTARY_PROFILE"
    UNIVERSAL=1
    CREATE_DMG=1
fi

[[ -f "$INFO_PLIST_SOURCE" ]] || fail "missing Resources/Info.plist"
[[ -f "$ENTITLEMENTS" ]] || fail "missing Resources/CodexWave.entitlements"
[[ -f "$APP_ICON_SOURCE" ]] || fail "missing Resources/AppIcon.icns"
/usr/bin/plutil -lint "$INFO_PLIST_SOURCE" "$ENTITLEMENTS" >/dev/null

if [[ "$UNIVERSAL" == 1 ]]; then
    /usr/bin/swift build \
        --build-system native \
        --package-path "$ROOT_DIR" \
        --configuration release \
        --arch arm64 \
        --build-path "$BUILD_DIR"
    /usr/bin/swift build \
        --build-system native \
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
        --build-system native \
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
/usr/bin/install -m 0644 "$ROOT_DIR/Resources/Sparkle-LICENSE.txt" "$APP_DIR/Contents/Resources/Sparkle-LICENSE.txt"
/bin/mkdir -p "$APP_DIR/Contents/Frameworks"
[[ -d "$SPARKLE_SOURCE" ]] || fail "Sparkle framework was not resolved by SwiftPM"
/usr/bin/ditto "$SPARKLE_SOURCE" "$APP_DIR/Contents/Frameworks/Sparkle.framework"
/usr/bin/printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"

sign_sparkle() {
    local framework="$APP_DIR/Contents/Frameworks/Sparkle.framework"
    local code
    local -a options
    options=(--force --sign "${SIGN_IDENTITY:--}")
    if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
        options+=(--options runtime --timestamp)
    fi
    for code in \
        "$framework/Versions/B/Autoupdate" \
        "$framework/Versions/B/Updater.app" \
        "$framework/Versions/B/XPCServices/Downloader.xpc" \
        "$framework/Versions/B/XPCServices/Installer.xpc" \
        "$framework"; do
        /usr/bin/codesign "${options[@]}" "$code"
    done
}
sign_sparkle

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
    /usr/bin/codesign --verify --deep --strict --all-architectures --verbose=2 "$bundle"
}

verify_universal_architectures() {
    local bundle="$1"
    local architecture
    # Check one architecture per invocation for compatibility with newer lipo versions.
    for architecture in arm64 x86_64; do
        /usr/bin/lipo "$bundle/Contents/MacOS/CodexWave" -verify_arch "$architecture"
        /usr/bin/lipo "$bundle/Contents/MacOS/codexwave-hook" -verify_arch "$architecture"
    done
}

verify_minimum_system_version() {
    local bundle="$1"
    local declared_version
    local executable
    local discovered_version
    local found_version

    declared_version="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' \
        "$bundle/Contents/Info.plist")"
    [[ -n "$declared_version" ]] || fail "LSMinimumSystemVersion is missing"

    for executable in \
        "$bundle/Contents/MacOS/CodexWave" \
        "$bundle/Contents/MacOS/codexwave-hook"; do
        found_version=0
        while IFS= read -r discovered_version; do
            found_version=1
            [[ "$discovered_version" == "$declared_version" ]] \
                || fail "$executable targets macOS $discovered_version, not declared $declared_version"
        done < <(/usr/bin/vtool -show-build "$executable" | /usr/bin/awk '$1 == "minos" { print $2 }')
        [[ "$found_version" == 1 ]] || fail "could not read the deployment target from $executable"
    done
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

signing_field() {
    local code_path="$1"
    local field="$2"
    /usr/bin/codesign -dvvv "$code_path" 2>&1 \
        | /usr/bin/awk -F= -v key="$field" '$1 == key { print $2; exit }'
}

verify_developer_id_signature() {
    local code_path="$1"
    local authority
    local team_identifier
    local debug_entitlement

    authority="$(signing_field "$code_path" Authority)"
    [[ "$authority" == Developer\ ID\ Application:* ]] \
        || fail "$code_path is not signed with Developer ID Application"
    team_identifier="$(signing_field "$code_path" TeamIdentifier)"
    [[ -n "$team_identifier" && "$team_identifier" != "not set" ]] \
        || fail "$code_path has no signing team identifier"
    verify_hardened_signature "$code_path"

    debug_entitlement="$(
        /usr/bin/codesign -d --entitlements :- "$code_path" 2>/dev/null \
            | /usr/bin/plutil -extract com.apple.security.get-task-allow raw -o - - 2>/dev/null \
            || true
    )"
    [[ "$debug_entitlement" != "true" ]] \
        || fail "$code_path has the debug-only get-task-allow entitlement"
}

verify_signatures "$APP_DIR"
verify_minimum_system_version "$APP_DIR"

if [[ "$AD_HOC" == 0 ]]; then
    verify_hardened_signature "$HOOK_EXECUTABLE"
    verify_hardened_signature "$APP_DIR"
fi

if [[ "$UNIVERSAL" == 1 ]]; then
    verify_universal_architectures "$APP_DIR"
fi

notarize_dmg() {
    local image_path="$1"
    local version="$2"
    local result_path="$BUILD_DIR/CodexWave-$version-dmg-notary-result.json"
    local log_path="$BUILD_DIR/CodexWave-$version-dmg-notary-log.json"
    local status
    local submission_id
    local issue_severity
    local -a authentication

    authentication=(--keychain-profile "$NOTARY_PROFILE")
    if [[ -n "$NOTARY_KEYCHAIN" ]]; then
        authentication+=(--keychain "$NOTARY_KEYCHAIN")
    fi

    /bin/rm -f "$result_path" "$log_path"
    if ! /usr/bin/xcrun notarytool submit \
        "$image_path" \
        --wait \
        --timeout 60m \
        "${authentication[@]}" \
        --output-format json > "$result_path"; then
        fail "notary submission failed; inspect $result_path"
    fi

    /usr/bin/plutil -lint "$result_path" >/dev/null \
        || fail "notarytool returned invalid JSON in $result_path"
    status="$(/usr/bin/plutil -extract status raw -o - "$result_path" 2>/dev/null || true)"
    submission_id="$(/usr/bin/plutil -extract id raw -o - "$result_path" 2>/dev/null || true)"
    [[ "$status" == "Accepted" ]] \
        || fail "notarization status was '${status:-unknown}', not Accepted"
    [[ -n "$submission_id" ]] || fail "notarytool did not return a submission ID"

    /usr/bin/xcrun notarytool log \
        "$submission_id" \
        "$log_path" \
        "${authentication[@]}"
    /usr/bin/plutil -lint "$log_path" >/dev/null \
        || fail "notarytool returned an invalid log in $log_path"
    issue_severity="$(
        /usr/bin/plutil -extract issues.0.severity raw -o - "$log_path" 2>/dev/null \
            || true
    )"
    [[ -z "$issue_severity" ]] \
        || fail "notarization log contains a $issue_severity issue; inspect $log_path"
}

verify_developer_id_dmg_signature() {
    local image_path="$1"
    local details
    local authority
    local timestamp

    details="$(/usr/bin/codesign -dvvv "$image_path" 2>&1)"
    authority="$(/usr/bin/awk -F= '/^Authority=/{print $2; exit}' <<<"$details")"
    [[ "$authority" == Developer\ ID\ Application:* ]] \
        || fail "$image_path is not signed with Developer ID Application"
    timestamp="$(/usr/bin/awk -F= '/^Timestamp=/{sub(/^Timestamp=/, ""); print; exit}' <<<"$details")"
    [[ -n "$timestamp" && "$timestamp" != "none" ]] \
        || fail "secure timestamp is missing from $image_path"
}

verify_dmg_contents() (
    set -euo pipefail
    local image_path="$1"
    local require_gatekeeper="$2"
    local mount_root
    local mounted=0

    mount_root="$(/usr/bin/mktemp -d "$BUILD_DIR/CodexWave.mount.XXXXXX")"
    cleanup_mount() {
        if [[ "$mounted" == 1 ]]; then
            /usr/sbin/diskutil eject "$mount_root" >/dev/null 2>&1 \
                || /usr/bin/hdiutil detach -quiet "$mount_root" >/dev/null 2>&1 \
                || true
        fi
        /bin/rmdir "$mount_root" >/dev/null 2>&1 || true
    }
    trap cleanup_mount EXIT INT TERM

    /usr/bin/hdiutil attach \
        -quiet \
        -readonly \
        -nobrowse \
        -noautoopen \
        -mountpoint "$mount_root" \
        "$image_path"
    mounted=1

    [[ -d "$mount_root/CodexWave.app" ]] || fail "DMG does not contain CodexWave.app"
    [[ -L "$mount_root/Applications" ]] || fail "DMG does not contain an Applications symlink"
    [[ "$(/usr/bin/readlink "$mount_root/Applications")" == "/Applications" ]] \
        || fail "DMG Applications symlink has the wrong target"

    verify_signatures "$mount_root/CodexWave.app"
    verify_universal_architectures "$mount_root/CodexWave.app"
    verify_minimum_system_version "$mount_root/CodexWave.app"

    if [[ "$require_gatekeeper" == 1 ]]; then
        verify_developer_id_signature "$mount_root/CodexWave.app/Contents/MacOS/codexwave-hook"
        verify_developer_id_signature "$mount_root/CodexWave.app"
        [[ "$(signing_field "$mount_root/CodexWave.app" TeamIdentifier)" \
            == "$(signing_field "$mount_root/CodexWave.app/Contents/MacOS/codexwave-hook" TeamIdentifier)" ]] \
            || fail "app and helper use different signing teams"
        /usr/sbin/spctl --assess --type execute --verbose=2 "$mount_root/CodexWave.app"
    fi
)

package_dmg() (
    set -euo pipefail
    local target_path="$1"
    local version="$2"
    local release_build="$3"
    local work_root
    local staging_root
    local work_image

    work_root="$(/usr/bin/mktemp -d "$BUILD_DIR/CodexWave.dmg.XXXXXX")"
    staging_root="$work_root/root"
    work_image="$work_root/CodexWave.dmg"
    cleanup_package() {
        case "$work_root" in
            "$BUILD_DIR"/CodexWave.dmg.*) /bin/rm -rf "$work_root" ;;
            *) fail "refusing to clean unexpected package path: $work_root" ;;
        esac
    }
    trap cleanup_package EXIT INT TERM

    /bin/mkdir -p "$staging_root"
    /usr/bin/ditto "$APP_DIR" "$staging_root/CodexWave.app"
    /bin/ln -s /Applications "$staging_root/Applications"
    /usr/bin/hdiutil create \
        -quiet \
        -fs HFS+ \
        -format UDZO \
        -volname CodexWave \
        -srcfolder "$staging_root" \
        "$work_image"

    if [[ "$release_build" == 1 ]]; then
        /usr/bin/codesign \
            --force \
            --timestamp \
            --identifier com.codexwave.CodexWave.dmg \
            --sign "$SIGN_IDENTITY" \
            "$work_image"
    else
        /usr/bin/codesign \
            --force \
            --identifier com.codexwave.CodexWave.dmg \
            --sign - \
            "$work_image"
    fi

    /usr/bin/codesign --verify --strict --verbose=2 "$work_image"
    /usr/bin/hdiutil verify "$work_image" >/dev/null

    if [[ "$release_build" == 1 ]]; then
        verify_developer_id_dmg_signature "$work_image"
        notarize_dmg "$work_image" "$version"
        /usr/bin/xcrun stapler staple "$work_image"
        /usr/bin/xcrun stapler validate "$work_image"
        /usr/bin/codesign --verify --strict --verbose=2 "$work_image"
        verify_developer_id_dmg_signature "$work_image"
        /usr/bin/hdiutil verify "$work_image" >/dev/null
        /usr/sbin/spctl \
            --assess \
            --type open \
            --context context:primary-signature \
            --verbose=2 \
            "$work_image"
    fi

    verify_dmg_contents "$work_image" "$release_build"

    if [[ -e "$target_path" || -L "$target_path" ]]; then
        if [[ "$release_build" == 1 ]]; then
            fail "release asset already exists: $target_path"
        fi
        case "$target_path" in
            "$BUILD_DIR"/*-local-unnotarized.dmg) /bin/rm -f "$target_path" ;;
            *) fail "refusing to replace unexpected DMG path: $target_path" ;;
        esac
    fi
    /bin/mkdir -p "$(/usr/bin/dirname "$target_path")"
    /bin/mv "$work_image" "$target_path"
)

write_release_checksum() (
    set -euo pipefail
    local image_path="$1"
    local checksum_path="$2"
    local image_name
    local temporary_path

    case "$checksum_path" in
        "$DIST_DIR"/CodexWave-*-universal.dmg.sha256) ;;
        *) fail "refusing to write unexpected checksum path: $checksum_path" ;;
    esac

    image_name="$(/usr/bin/basename "$image_path")"
    /bin/mkdir -p "$DIST_DIR"
    temporary_path="$(/usr/bin/mktemp "$DIST_DIR/.CodexWave.sha256.XXXXXX")"
    cleanup_checksum() {
        case "$temporary_path" in
            "$DIST_DIR"/.CodexWave.sha256.*) /bin/rm -f "$temporary_path" ;;
        esac
    }
    trap cleanup_checksum EXIT INT TERM

    (
        cd "$DIST_DIR"
        /usr/bin/shasum -a 256 "$image_name" > "$temporary_path"
    )
    /bin/mv "$temporary_path" "$checksum_path"
    trap - EXIT
)

FINAL_DMG=""
FINAL_CHECKSUM=""

if [[ "$CREATE_DMG" == 1 ]]; then
    VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")"
    [[ "$VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z.-]*$ ]] \
        || fail "CFBundleShortVersionString is not safe for a DMG name"

    if [[ "$NOTARIZE" == 1 ]]; then
        verify_developer_id_signature "$HOOK_EXECUTABLE"
        verify_developer_id_signature "$APP_DIR"
        [[ "$(signing_field "$APP_DIR" TeamIdentifier)" \
            == "$(signing_field "$HOOK_EXECUTABLE" TeamIdentifier)" ]] \
            || fail "app and helper use different signing teams"
        if [[ -x /usr/bin/syspolicy_check ]]; then
            /usr/bin/syspolicy_check notary-submission "$APP_DIR" --verbose
        fi

        DMG_NAME="CodexWave-$VERSION-universal.dmg"
        FINAL_DMG="$DIST_DIR/$DMG_NAME"
        FINAL_CHECKSUM="$FINAL_DMG.sha256"
        [[ ! -e "$FINAL_DMG" && ! -L "$FINAL_DMG" ]] \
            || fail "release asset already exists: $FINAL_DMG"
        [[ ! -e "$FINAL_CHECKSUM" && ! -L "$FINAL_CHECKSUM" ]] \
            || fail "release checksum already exists: $FINAL_CHECKSUM"

        package_dmg "$FINAL_DMG" "$VERSION" 1
        write_release_checksum "$FINAL_DMG" "$FINAL_CHECKSUM"
    else
        FINAL_DMG="$BUILD_DIR/CodexWave-$VERSION-local-unnotarized.dmg"
        package_dmg "$FINAL_DMG" "$VERSION" 0
    fi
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
    verify_minimum_system_version "$INSTALL_STAGE_BUNDLE"
    if [[ "$UNIVERSAL" == 1 ]]; then
        verify_universal_architectures "$INSTALL_STAGE_BUNDLE"
    fi
    if [[ "$NOTARIZE" == 1 ]]; then
        verify_developer_id_signature "$INSTALL_STAGE_BUNDLE/Contents/MacOS/codexwave-hook"
        verify_developer_id_signature "$INSTALL_STAGE_BUNDLE"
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
if [[ -n "$FINAL_DMG" ]]; then
    if [[ "$NOTARIZE" == 1 ]]; then
        echo "Release DMG: $FINAL_DMG"
        echo "SHA-256: $FINAL_CHECKSUM"
    else
        echo "Local packaging test DMG: $FINAL_DMG"
        echo "This DMG is not notarized and must not be published."
    fi
fi
