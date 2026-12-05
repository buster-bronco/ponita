# Ponita

iPad painting app that reads and writes Krita `.kra` files.

## Layout

- `Sources/` — app (SwiftUI)
- `Packages/KraKit/` — `.kra` read/write
- `Packages/FillKit/` — fill tool
- `Resources/Brushes/` — bundled brush presets
- `project.yml` — XcodeGen spec; the `.xcodeproj` is generated

## Setup

Needs Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and `jq`.

```sh
make run    # build + launch in simulator (SIM="iPad ..." to pick one)
make test   # package tests
```

On a physical iPad, put `TEAM := <team id>` in `local.mk`, then `make ipad`.

To preload files, drop `.kra`s in `examples/kra/` and run `make seed` (or `make ipad-seed`).

## License

[MIT](LICENSE)
