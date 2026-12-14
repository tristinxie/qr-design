# Architecture

## App and rendering

`Sources/QRDesign.swift` contains the native AppKit editor and rendering pipeline. `DesignOptions` carries the current design; `DesignEditor` manages the window, controls, and export flow. `SectionEditor` controls the caption/image sections. `QRRenderer` builds the matrix, draws its modules, applies images, composes captions, and verifies exports.

The app starts with an empty URL. It performs no remote lookup and does not persist design settings between launches. Images and designs are processed locally.

## QR encoder

`Sources/QRDesignBridge.c` includes the bundled `Vendor/Nayuki/qrcodegen.c` directly. Compile only the bridge; compiling the encoder separately would duplicate its symbols. The bridge uses encoder internals to expose structural cells and the interleaved Reed–Solomon codeword/block mapping. Keep the bundled encoder and bridge in sync when updating the dependency.

All codes use correction level H. The shape mosaic can change non-structural modules, bounded to 65% of the per-block correction capacity. Logo detail selects a minimum QR version of 12, 20, or 28. These budgets are conservative design constraints, not a guarantee of scan success.

## Color and image modes

The QR fill can be solid or a three-stop gradient. The eight direction vectors determine how the stops map across the pattern. Preset and custom gradients share the same interpolation and contrast-adjustment code. Changing the QR gradient does not change the shape-mosaic occupancy pattern or intentionally recolor opaque photo pixels.

Center mode removes modules overlapping the visible logo contour and its border. Transparent holes can retain the underlying QR. Color mosaic samples photo colors. Shape mosaic additionally alters selected modules and their geometry to emphasize the image silhouette and local details.

## Export verification

`verifiedPNG` checks the rendered QR at full and reduced sizes, composes the full layout, encodes the PNG, then decodes that PNG at full and reduced sizes. Vision is the primary reader; Core Image is the fallback when Vision finds no payload. Every successful read must return exactly the expected URL. Failed checks prevent export and keep the user's settings.

## Tests

Tests are separate from the application source. The runner assembles a temporary Swift entry point from the app implementation before its `// Program entry point.` marker, `Tests/Fixtures.swift`, and the selected test suite. This avoids maintaining duplicate copies of the app inside tests while keeping a simple command-line build.

`Fixtures.swift` generates a transparent test image using Core Graphics. Test binaries, generated PNGs, snapshots, and reports stay under the ignored `build/` directory.

## Packaging

`Resources/Info.plist` is the version source. The scripts compile for `arm64-apple-macosx14.0`, copy the icon and third-party notice into the app, ad-hoc sign it, and verify its signature. No network dependency installation occurs during build or test.
