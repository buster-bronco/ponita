# Ponita

iPad painting app that reads and writes Krita `.kra` files. 

Ponita is an independent project for myself. It is not affiliated with the Krita Foundation. I hope you find it useful.

## Layout

- `Sources/` — app (SwiftUI)
- `Packages/KraKit/` — `.kra` read/write
- `Packages/FillKit/` — fill tool
- `Packages/LibraryKit/` — file names in the library folder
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

## Credits

- [liblzf](http://software.schmorp.de/pkg/liblzf.html) by Marc Lehmann (BSD-2), vendored in `Packages/KraKit/Sources/CLZF`
- [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) by Thomas Zoechling (MIT)
- [AEXML](https://github.com/tadija/AEXML) by Marko Tadić (MIT)
- Krita 4 default brushes by David Revoy, Ramon Miranda and the [Krita](https://krita.org) contributors

## License

[MIT](LICENSE)
