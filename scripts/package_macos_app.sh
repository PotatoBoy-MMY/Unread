#!/usr/bin/env bash
#
#  package_macos_app.sh
#  PaperReader
#
#  作用：编译「不读论文」（内部标识 PaperReader）release 可执行文件，组装标准 macOS .app Bundle、签名，并生成可直接拖曳安装的 .dmg 磁盘映像。
#  运行：在仓库根目录执行 `scripts/package_macos_app.sh`（可通过环境变量覆盖 VERSION、CREATE_DMG、CREATE_ZIP、CODE_SIGN_IDENTITY 等）。
#  输入：Package.swift 工程源码、资源 Bundle、可选 ChromeExtension/PaperReaderConnector 与签名/公证环境变量。
#  输出：dist/macos/不读论文.app，以及 dist/macos/PaperReader-macos-<VERSION>-<ARCH>.dmg（可选同时生成 .zip）。
#  注意事项：常规本地开发与测试不要运行此脚本；仅在手动发版或 GitHub Actions Release 流水线中执行。
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

cd "${REPO_ROOT}"

APP_NAME="${APP_NAME:-不读论文}"
EXECUTABLE_NAME="${EXECUTABLE_NAME:-PaperReader}"
BUNDLE_IDENTIFIER="${BUNDLE_IDENTIFIER:-com.potatoboy.paperreader}"
VERSION="${VERSION:-0.1.1}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
CONFIGURATION="${CONFIGURATION:-release}"
RESOURCE_BUNDLE_NAME="${RESOURCE_BUNDLE_NAME:-PaperReader_PaperReaderCore.bundle}"
DIST_ROOT="${DIST_ROOT:-${REPO_ROOT}/dist/macos}"
APP_DIR="${DIST_ROOT}/${APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
WORK_DIR="${DIST_ROOT}/.work"
CREATE_DMG="${CREATE_DMG:-1}"
CREATE_ZIP="${CREATE_ZIP:-0}"

require_command() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "error: missing required command: $1" >&2
        exit 1
    fi
}

generate_icon() {
    local iconset_dir="${WORK_DIR}/AppIcon.iconset"
    local swift_file="${WORK_DIR}/generate_app_icon.swift"
    local output_icns="${RESOURCES_DIR}/AppIcon.icns"
    local source_png="${APP_ICON_PNG_PATH:-${REPO_ROOT}/Sources/PaperReaderCore/Resources/branding/AppIcon.png}"

    if [[ -n "${APP_ICON_PATH:-}" ]]; then
        cp "${APP_ICON_PATH}" "${output_icns}"
        return
    fi

    if [[ "${SKIP_ICON_GENERATION:-0}" == "1" ]]; then
        echo "Skipping app icon generation because SKIP_ICON_GENERATION=1."
        return
    fi

    if [[ ! -f "${source_png}" ]]; then
        echo "error: source app icon PNG not found at ${source_png}" >&2
        exit 1
    fi

    require_command iconutil

    rm -rf "${iconset_dir}"
    mkdir -p "${iconset_dir}"

    cat > "${swift_file}" <<'SWIFT'
import AppKit
import Foundation

let sourceURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: false)
let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)

guard let sourceImage = NSImage(contentsOf: sourceURL) else {
    fputs("error: failed to load source icon image at \(sourceURL.path)\n", stderr)
    exit(1)
}

struct IconSpec {
    let points: Int
    let scale: Int
    let filename: String
}

let specs = [
    IconSpec(points: 16, scale: 1, filename: "icon_16x16.png"),
    IconSpec(points: 16, scale: 2, filename: "icon_16x16@2x.png"),
    IconSpec(points: 32, scale: 1, filename: "icon_32x32.png"),
    IconSpec(points: 32, scale: 2, filename: "icon_32x32@2x.png"),
    IconSpec(points: 128, scale: 1, filename: "icon_128x128.png"),
    IconSpec(points: 128, scale: 2, filename: "icon_128x128@2x.png"),
    IconSpec(points: 256, scale: 1, filename: "icon_256x256.png"),
    IconSpec(points: 256, scale: 2, filename: "icon_256x256@2x.png"),
    IconSpec(points: 512, scale: 1, filename: "icon_512x512.png"),
    IconSpec(points: 512, scale: 2, filename: "icon_512x512@2x.png")
]

func writeIcon(_ spec: IconSpec) throws {
    let pixels = spec.points * spec.scale
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ),
    let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw NSError(domain: "PaperReaderIcon", code: 1)
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high

    let canvasSize = CGFloat(pixels)
    let insetRatio: CGFloat = (1024.0 - 824.0) / (2.0 * 1024.0)
    let inset = canvasSize * insetRatio
    let drawRect = NSRect(
        x: inset,
        y: inset,
        width: canvasSize - inset * 2.0,
        height: canvasSize - inset * 2.0
    )

    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -canvasSize * 0.012)
    shadow.shadowBlurRadius = canvasSize * 0.025
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
    shadow.set()

    sourceImage.draw(
        in: drawRect,
        from: .zero,
        operation: .sourceOver,
        fraction: 1.0
    )

    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()

    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "PaperReaderIcon", code: 2)
    }
    try data.write(to: outputDirectory.appendingPathComponent(spec.filename))
}

for spec in specs {
    try writeIcon(spec)
}
SWIFT

    swift "${swift_file}" "${source_png}" "${iconset_dir}"
    iconutil -c icns "${iconset_dir}" -o "${output_icns}"
}

sign_app() {
    local identity="${CODE_SIGN_IDENTITY:-}"

    if [[ "${SKIP_SIGNING:-0}" == "1" ]]; then
        echo "Skipping code signing because SKIP_SIGNING=1."
        return
    fi

    require_command codesign

    if [[ -z "${identity}" ]]; then
        identity="-"
        echo "No CODE_SIGN_IDENTITY provided; using ad-hoc signing."
    fi

    local sign_args=(--force --sign "${identity}")
    if [[ "${identity}" != "-" ]]; then
        sign_args+=(--options runtime --timestamp)
    fi

    codesign "${sign_args[@]}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
    codesign "${sign_args[@]}" "${APP_DIR}"
    codesign --verify --deep --strict --verbose=2 "${APP_DIR}"
}

notarize_app_if_requested() {
    local profile="${NOTARYTOOL_PROFILE:-}"

    if [[ -z "${profile}" ]]; then
        return
    fi

    require_command xcrun

    ditto -c -k --keepParent "${APP_DIR}" "${ZIP_PATH}"
    echo "Submitting ${ZIP_PATH} for notarization with keychain profile ${profile}."
    xcrun notarytool submit "${ZIP_PATH}" --keychain-profile "${profile}" --wait
    xcrun stapler staple "${APP_DIR}"
    spctl --assess --type execute --verbose "${APP_DIR}"

    if [[ "${CREATE_ZIP}" == "1" ]]; then
        ditto -c -k --keepParent "${APP_DIR}" "${ZIP_PATH}"
    else
        rm -f "${ZIP_PATH}"
    fi
}

require_command swift
require_command ditto
require_command plutil

mkdir -p "${DIST_ROOT}" "${WORK_DIR}"
rm -rf "${APP_DIR}"

build_args=(-c "${CONFIGURATION}" --product "${EXECUTABLE_NAME}")
if [[ -n "${SWIFT_TRIPLE:-}" ]]; then
    build_args+=(--triple "${SWIFT_TRIPLE}")
fi

if [[ "${SKIP_BUILD:-0}" == "1" ]]; then
    echo "Skipping SwiftPM build because SKIP_BUILD=1."
else
    echo "Building ${EXECUTABLE_NAME} (${CONFIGURATION})."
    swift build "${build_args[@]}"
fi

show_bin_args=(-c "${CONFIGURATION}" --show-bin-path)
if [[ -n "${SWIFT_TRIPLE:-}" ]]; then
    show_bin_args+=(--triple "${SWIFT_TRIPLE}")
fi
BUILD_DIR="$(swift build "${show_bin_args[@]}")"
EXECUTABLE_PATH="${BUILD_DIR}/${EXECUTABLE_NAME}"
RESOURCE_BUNDLE_PATH="${BUILD_DIR}/${RESOURCE_BUNDLE_NAME}"

if [[ ! -x "${EXECUTABLE_PATH}" ]]; then
    echo "error: executable not found at ${EXECUTABLE_PATH}" >&2
    exit 1
fi

if [[ ! -d "${RESOURCE_BUNDLE_PATH}" ]]; then
    echo "error: resource bundle not found at ${RESOURCE_BUNDLE_PATH}" >&2
    exit 1
fi

mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp "${EXECUTABLE_PATH}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
cp -R "${RESOURCE_BUNDLE_PATH}" "${RESOURCES_DIR}/${RESOURCE_BUNDLE_NAME}"

if [[ -d "${REPO_ROOT}/ChromeExtension/PaperReaderConnector" ]]; then
    mkdir -p "${RESOURCES_DIR}/ChromeExtension"
    ditto "${REPO_ROOT}/ChromeExtension/PaperReaderConnector" "${RESOURCES_DIR}/ChromeExtension/PaperReaderConnector"
fi

generate_icon

cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_IDENTIFIER}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 PaperReader contributors.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
PLIST

plutil -lint "${CONTENTS_DIR}/Info.plist"
chmod +x "${MACOS_DIR}/${EXECUTABLE_NAME}"

sign_app

ARCH_LABEL="$(lipo -archs "${MACOS_DIR}/${EXECUTABLE_NAME}" 2>/dev/null | tr ' ' '-')"
ARCH_LABEL="${ARCH_LABEL:-$(uname -m)}"
ZIP_PATH="${DIST_ROOT}/PaperReader-macos-${VERSION}-${ARCH_LABEL}.zip"
DMG_PATH="${DIST_ROOT}/PaperReader-macos-${VERSION}-${ARCH_LABEL}.dmg"

rm -f "${ZIP_PATH}" "${DMG_PATH}"

if [[ "${CREATE_ZIP}" == "1" && -z "${NOTARYTOOL_PROFILE:-}" ]]; then
    ditto -c -k --keepParent "${APP_DIR}" "${ZIP_PATH}"
fi

notarize_app_if_requested

if [[ "${CREATE_DMG}" == "1" ]]; then
    require_command hdiutil
    DMG_STAGING_DIR="${WORK_DIR}/dmg-root"
    rm -rf "${DMG_STAGING_DIR}"
    mkdir -p "${DMG_STAGING_DIR}"
    ditto "${APP_DIR}" "${DMG_STAGING_DIR}/${APP_NAME}.app"
    ln -s /Applications "${DMG_STAGING_DIR}/Applications"
    DMG_CREATED=0
    for ATTEMPT in 1 2 3 4 5; do
        if hdiutil create -volname "${APP_NAME}" -srcfolder "${DMG_STAGING_DIR}" -ov -format UDZO "${DMG_PATH}"; then
            DMG_CREATED=1
            break
        fi
        rm -f "${DMG_PATH}"
        if [[ "${ATTEMPT}" -lt 5 ]]; then
            DELAY=$((ATTEMPT * 3))
            echo "warn: hdiutil create failed (attempt ${ATTEMPT}/5), retrying in ${DELAY}s..." >&2
            sleep "${DELAY}"
        fi
    done
    if [[ "${DMG_CREATED}" -ne 1 ]]; then
        echo "error: hdiutil create failed after 5 attempts" >&2
        exit 1
    fi
    rm -rf "${DMG_STAGING_DIR}"

    if [[ -n "${NOTARYTOOL_PROFILE:-}" ]]; then
        xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARYTOOL_PROFILE}" --wait
        xcrun stapler staple "${DMG_PATH}"
    fi
fi

echo "Created app bundle: ${APP_DIR}"
if [[ "${CREATE_ZIP}" == "1" ]]; then
    echo "Created zip: ${ZIP_PATH}"
fi
if [[ "${CREATE_DMG}" == "1" ]]; then
    echo "Created dmg: ${DMG_PATH}"
fi
