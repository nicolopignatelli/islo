# islo

A living wallpaper for macOS that takes shape around your desktop icons.

islo sits in the menu bar and draws an animated scene behind your icons. Wherever
icons are, the scenery makes room for them: an island rises out of the sea, a
clearing opens in the forest, a platform lights up on the grid. Move an icon and
the land follows. The light follows your clock, with long shadows in the morning
and evening and a moonlit version of every scene at night.

![Pixel Quest](docs/pixel.png)

## Themes

| | | |
|---|---|---|
| ![Island](docs/island.png) Island | ![Above the Clouds](docs/clouds.png) Above the Clouds | ![Frozen Lake](docs/lake.png) Frozen Lake |
| ![Desert Oasis](docs/oasis.png) Desert Oasis | ![Coral Reef](docs/reef.png) Coral Reef | ![Neon Grid](docs/grid.png) Neon Grid |
| ![Enchanted Forest](docs/forest.png) Enchanted Forest | ![ASCII City](docs/city.png) ASCII City | ![Pixel Quest](docs/pixel.png) Pixel Quest |

The screenshots use mock icons; on your Mac the scene forms around your own.

## Requirements

- macOS 13 or later, Apple Silicon or Intel
- To build: Xcode 15 or later

## Install

### Build from source

```sh
git clone https://github.com/nicolopignatelli/islo.git
cd islo
scripts/bundle.sh
open dist/islo.app
```

An app you build yourself opens without any Gatekeeper warning.

### Download

If you download a release instead: islo is not signed with an Apple Developer
ID, so macOS blocks it the first time. Open it once, then go to
**System Settings → Privacy & Security** and click **Open Anyway**.

### Permission

On first launch macOS asks whether islo may control Finder. islo uses this for
one thing: asking Finder where your desktop icons are. It reads positions only,
never file names or contents, and it makes no network connections.

## Use

Click the islo item in the menu bar to pick a theme, pause, quit, or have islo
start when you log in. With more than one display connected, **Show On** picks
which displays get the scene; each one forms around the icons that sit on it.

Command-line options, mostly useful when working on themes:

| Option | What it does |
|---|---|
| `--theme <name>` | Start on a theme: `island`, `clouds`, `lake`, `oasis`, `reef`, `grid`, `forest`, `city`, `pixel` |
| `--hour <0–24>` | Fix the time of day instead of following the clock |
| `--contact-sheet <dir>` | Render every theme over a set of mock icon layouts and exit |
| `--frames <dir>` | Render every theme's scene alone, without actors or mock icons, at a set of moments, and exit; compare two builds with `tools/compare_frames.py <before> <after>` |
| `--benchmark` | Print the GPU time of one frame of every theme and exit |

## Known limitations

- Finder reports an icon's new position when you drop it, not while you drag.

## How it works

- `IconWatcher` asks Finder for icon positions over Apple Events and re-reads
  them when the Desktop folder changes or the mouse is released.
- `DisplayScene` holds one window per display and keeps the icons that fall
  on it, converted from Finder's coordinates to the display's own.
- `IslandModel` turns the positions into a distance field.
- `Renderer` draws each theme with Metal: a ground pass that is cached, a scene
  pass that animates over it, and sprites for the things that move. All shaders
  are in the `Shader*.swift` files and compiled at launch, so the app is a
  single binary with no resource files.
- A scene pass runs for every pixel 24 times a second, so it does only what
  must be done per pixel and per frame:
  - Noise that slides across the screen, or stays where it is, is computed once
    into a `WorldCache`: a texture fixed to the world, wrapping around, that
    fills only the strip newly come into view each frame. A landscape keeps one
    per field (`Landscape.worldFields`), each at the resolution its detail
    needs; a still one at one texel per pixel is read back exactly.
  - Effects that only show on part of the picture (the lake, the stream, the
    foam behind the waterline) are worked out only there.
  - A landscape drawn on a grid of its own, the city's type or the pixel
    world, works out each cell once in a `CellPass`, and the scene reads the
    cell under each pixel.

  A change to a shader is checked against the build before it with `--frames`
  and `tools/compare_frames.py`, and its cost with `--benchmark`.
- `Daylight` works out the sun and moon from the system clock.

### Pixel Quest art

`Sources/islo/PixelArt.swift` is generated. The terrain, places, ship and eagle
are drawn by the Python scripts in `tools/pixelart`; run
`tools/pixelart/regenerate.sh` after changing them (needs Pillow and numpy).

## Acknowledgements

The idea of a wallpaper that reshapes itself around desktop icons comes from
[Deskland](https://deskland.app) for Windows. islo is an independent
implementation for macOS with its own scenes and artwork, and is not affiliated
with Deskland.

## Licence

[MIT](LICENSE)
