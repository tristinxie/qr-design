# QRDesign

<img src="Resources/IconSource/AppIcon-1024.png" width="128" alt="QRDesign icon">

A native macOS app for creating custom QR codes with logos, photo mosaics, gradients, and captions. All processing happens locally, and exported PNGs are checked against the exact destination URL.

## Features

- Centered logos and photo mosaics with transparency support.
- Square or circular modules, custom backgrounds, and three-color gradients with eight directions.
- Text and images above and below the QR code, with adjustable typography and spacing.
- Maximum error correction and scan verification before export.

## Demos

### GitHub · Text and color

Custom fonts, text colors, spacing, and a warm background.

<img src="docs/images/github.png" width="720" alt="QRDesign with a GitHub QR code, navy modules, cream background, and custom text controls">

### YouTube · Shape mosaic

A play-button image forms a mosaic with adjustable coverage, strength, and detail.

<img src="docs/images/youtube.png" width="720" alt="QRDesign with a YouTube QR code shaped around a red play-button mosaic and its image controls">

### Instagram · Custom gradient

Three custom colors blend diagonally across circular modules, with matching captions.

<img src="docs/images/instagram.png" width="720" alt="QRDesign with an Instagram QR code and orange, pink, and purple gradient controls">

## Requirements

- macOS 14 or later on Apple Silicon.
- Apple Command Line Tools for building (`xcode-select --install`).

## Build and run

```sh
bash scripts/build.sh
open build/QRDesign.app
```

All dependencies are included. The first build creates a compiler cache and may take longer.

## Package and test

```sh
bash scripts/package.sh       # Create a release ZIP in dist/
bash scripts/test.sh          # Run scan tests
bash scripts/test.sh --ui     # Run native interface tests
```

Builds and test results are saved under `build/` and excluded from Git. Tests require an Apple Silicon Mac with a logged-in desktop session. Release builds are ad-hoc signed; Apple notarization is not configured.

## Documentation

- [Command-line usage](docs/COMMAND_LINE.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Third-party notices](THIRD_PARTY_NOTICES.txt) — includes the MIT-licensed Project Nayuki QR encoder.
