# Optional command-line usage

The normal interface is the app window. The command-line path is useful for batch exports and requires a URL and image path.

```sh
build/QRDesign.app/Contents/MacOS/QRDesign --help
```

Example with a centered logo and custom gradient:

```sh
build/QRDesign.app/Contents/MacOS/QRDesign \
  'https://example.com' '/path/to/logo.png' './Generated-QRs' \
  --size 18 --shape circles \
  --gradient-colors '#D96512,#9C296D,#173B57' \
  --gradient-direction bottom-left-top-right
```

`--gradient-colors` takes exactly three six-digit hex colors, in start/middle/end order. Alternatively, `--gradient` accepts Sunset, Ocean, Aurora, Berry, Forest, or Ember. If both are supplied, the last palette option wins.

Direction values are `left-right`, `right-left`, `bottom-top`, `top-bottom`, `bottom-left-top-right`, `top-right-bottom-left`, `bottom-right-top-left`, and `top-left-bottom-right`.

For a shape mosaic:

```sh
build/QRDesign.app/Contents/MacOS/QRDesign \
  'https://example.com' '/path/to/photo.png' './Generated-QRs' \
  --image-mode mosaic --mosaic-size 85 --shape-strength 100 \
  --logo-detail 100 --shape circles
```

Use `--image-mode center`, `mosaic`, or `color-mosaic`. The help command lists background, text, font, image, and spacing options. Quote paths with spaces and all hex colors. Export verification is the same as in the app; a scan failure exits with an error and saves no PNG.
