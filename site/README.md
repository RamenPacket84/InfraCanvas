# InfraCanvas Website

This folder contains the static website for InfraCanvas.

- Website: `https://infra-canvas.com`
- App source: `https://github.com/RamenPacket84/InfraCanvas`
- Documentation: `https://github.com/RamenPacket84/InfraCanvas/wiki`

## Local preview

Run `python3 -m http.server 8000 --bind 127.0.0.1 --directory site` from the repository root, then open [the local site](http://127.0.0.1:8000/). No build step is needed.

## Terraform example

The download contains the two sample configuration files for viewing in InfraCanvas. Refresh it and the matching screenshots from the repository root after changes to the fixture or import preview.

```sh
(cd Tests/InfraCanvasTests/Fixtures && zip -X -FS ../../../site/assets/ThreeTier.zip ThreeTier/network.tf ThreeTier/services.tf)
cp Docs/Samples/Import/Dark.png site/assets/terraform-preview.png
cp Docs/Samples/Import/Canvas.png site/assets/terraform-canvas.png
```

Check the resource and connection counts against the preview before deploying.
