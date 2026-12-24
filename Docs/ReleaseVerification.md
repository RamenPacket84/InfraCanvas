# Phase 4.5 release verification

Verified on Apple silicon with macOS 27.3.1 on 2026-12-24. The local build passed the automated checks and the current-board import smoke test. Distribution approval remains separate.

## Repeatable checks

Run from the repository root. Use a new temporary folder so verification leaves the reference samples intact.

```sh
set -e
output="$(mktemp -d)"
mkdir -p "$output/Import"
swift test
TERRAFORM_SAMPLE_DIR="$output" TERRAFORM_UI_SAMPLES="$output/Import" swift test -c release
xcodebuild -project InfraCanvas.xcodeproj -scheme InfraCanvas -configuration Debug -derivedDataPath "$output/Derived" build
xcodebuild -project InfraCanvas.xcodeproj -scheme InfraCanvas -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$output/Derived" build
app="$output/Derived/Build/Products/Release/InfraCanvas.app"
plutil -lint "$app/Contents/Info.plist"
arches="$(lipo -archs "$app/Contents/MacOS/InfraCanvas")"
for arch in arm64 x86_64; do
    echo "$arches" | grep -qw "$arch"
done
codesign --verify --deep --strict --verbose=2 "$app"
bash -n scripts/package_release.sh
git diff --check
```

| Check | Observed result |
| --- | --- |
| SwiftPM Debug and Release | 173 tests passed in each configuration, zero failures. Release included offscreen captures. |
| Xcode Debug and Release | Both built. Release contains arm64 and x86_64 slices targeting macOS 14.0. Xcode skipped optional App Intents metadata extraction. |
| Release bundle | Property list and strict signature verification passed with access to macOS trust services. Both bundled parser licenses matched source. No Terraform fixtures or sample documents were bundled. |
| Document safety | Automated tests cover invalid documents, failed cuts and saves, page history, repeated imports, cancellation and stale results. |
| Terraform workflow | Automated checks cover all three destinations, editing, save/reopen, PNG, PDF and SVG, privacy, conditional relationships and unresolved inputs. |
| Performance and export | [Routing checks](RoutingPerformance.md) and PNG size and selection regressions passed. |
| Visual samples | All five [AppKit captures](Samples/Import/) and the [light](Samples/ThreeTier.png) and [dark](Samples/ThreeTier-Dark.png) exports were inspected and byte-identical to the existing samples on this host. Font rendering can differ across systems. |

## Live Release smoke test

1. On an empty board, choose **File → Import → Terraform Configuration…** and review [ThreeTier](../Tests/InfraCanvasTests/Fixtures/ThreeTier). Confirmed 2 files, AWS, 23 resources, 37 references, 1 VPC, 6 subnets, 1 module, 0 unmapped types and 1 warning.
2. Confirmed Architecture View showed 7 components, 7 zones and 10 connections. Dependency View updated to 13 components, 7 zones and 28 connections. Switching back restored the original counts.
3. Imported into Current Board. The canvas centered and selected 14 shapes at 35% zoom in the test window. All zones fit. The narrow inspector wrapped the existing Bulk Style color label.
4. Undo restored the clean empty board at 100%. Redo restored 14 shapes. After undo, a second preview cancelled with Escape left the board clean and empty.

## Before distribution

- Exercise New Document, New Page, windowless import, single-file selection, edit, save/reopen and each export through the native panels. Verify keyboard and VoiceOver navigation, dark appearance and a large-project drag on the target hardware.
- Run on macOS 14 and Intel hardware. Building both slices verifies compilation only.
- Include the untracked local package, application sources, fixtures, tests, resources and lockfiles in the release source set. Verify from a clean checkout and exclude unrelated local documents.
- Use the established distribution process for the final artifact. The locally signed Release build includes the development debugging entitlement. Check the distribution identity and entitlements, notarization, stapling and Gatekeeper on the packaged build. This verification did not create or submit a distribution image.
