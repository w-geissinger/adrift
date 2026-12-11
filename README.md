# Adrift

A KDE Plasma 6 wallpaper of procedural stars and nebulae that drift very slowly in
wandering directions. Nothing is a fixed image or video, so it suits OLED screens, and
all monitors show one continuous sky: a cloud on one screen's edge carries on to the next.

![Adrift on a 3440×1440 monitor, sped up about 65 times: clouds reshape and drift while a comet crosses](docs/media/adrift-preview.webp)

*About 13 minutes of sky, sped up roughly 65×. At normal speed the motion is barely noticeable.*

## Requirements

- KDE Plasma 6.4 or newer (developed on Plasma 6.8 with Qt 6.11, on Wayland)
- A GPU with OpenGL 3.3 or OpenGL ES 3.0

## Install

**From the KDE Store:** right-click the desktop → Desktop and Wallpaper → Get New Plugins,
search for "Adrift", install it, then choose Adrift as the wallpaper type.

**From source:**

```bash
git clone https://github.com/w-geissinger/adrift.git
cd adrift
./install.sh            # compile shaders, link into ~/.local/share/plasma/wallpapers, apply to every monitor
./install.sh --no-apply # same, but pick it yourself in Desktop and Wallpaper
./install.sh --restore  # back to the default image wallpaper
```

Compiling needs Qt's `qsb` (Fedora: `qt6-qtshadertools`, Ubuntu: `qt6-shader-baker`).
Without it, the committed `.qsb` files are used.

**After an update**, log out and back in (or run `systemctl --user restart plasma-plasmashell`).
Plasma keeps the previous version's QML and shaders loaded until the desktop shell restarts.

## Development

The source install symlinks `package/` into `~/.local/share/plasma/wallpapers/`, so edits
are live after `./install.sh --no-apply` and a plasmashell restart. Switching the wallpaper
away and back is not enough.

`./release.sh` builds `dist/adrift-<version>.tar.gz` for the KDE Store (version from
`package/metadata.json`) and checks that `kpackagetool6` accepts it.

## Settings

Right-click the desktop → Desktop and Wallpaper, with Adrift as the wallpaper type.

| Section | Settings |
|---|---|
| Motion | drift speed, minutes between direction changes (10 or more), largest turn, how fast cloud shapes change |
| Nebula | brightness, amount of cloud, wispiness, nebula star density (young stars inside the thicker clouds), dust lanes, glowing pockets (each: all the way left turns it off) |
| Stars | brightness, density, size, twinkle depth (how far a star dims), speed (how quickly a twinkle passes) and frequency (how often a star twinkles) |
| Deep sky | galaxies (amount, size, brightness, colours, which of three kinds appear, spiral arm fullness), star clusters (amount, size), black holes (amount, size, disc colours) |
| Events | comets (per hour, crossing time, size, brightness, colours), novas (per day, brightness) |
| Colours | background (presets or any colour); palette mode: one palette, take turns over time (hours per palette, fade length, a live "showing now / next" line), or mix across the sky (region size); built-in palettes and your own (five colours each: shadow, main, secondary, accent, bright cores) |
| Pausing and performance | pause under fullscreen apps / maximized windows / snapped or tiled windows that cover the whole monitor; redraws per second |

Plasma stores wallpaper settings per monitor, but Adrift keeps them identical. When the page
opens, it loads the settings of a monitor already running Adrift. On Apply, it copies the
settings you changed to every monitor running Adrift, through
`org.kde.PlasmaShell.evaluateScript` on D-Bus. "Reset settings to defaults" keeps your palettes.

The settings live under `[Containments][<id>][Wallpaper][io.github.w-geissinger.adrift][General]` in
`~/.config/plasma-org.kde.plasma.desktop-appletsrc`. Palette settings:
- `PaletteMode` is `single`, `rotate` or `mix`.
- `Palette` is the palette shown in single mode.
- `CustomPalettes` is JSON: `[{"name": "...", "colors": [five "#rrggbb"]}]`. Older three-colour entries are widened automatically.
- `ActivePalettes` is a JSON list of the names ticked for rotate and mix modes. Empty means all built-ins.

The multiplier settings are relative to the default look: 1.0 is the default.
The base values they scale are at the top of `package/contents/ui/main.qml`.

If you edit the file by hand, use the same values on every monitor's entry, then restart
plasmashell.

## Gallery

One sky across three monitors (two portrait, one ultrawide):

![The same sky continuing across a portrait, an ultrawide and another portrait monitor](docs/media/three-monitors.jpg)

The built-in palettes, or all of them mixed across the sky:

![The same scene in each of the eight built-in palettes and in mix mode](docs/media/palettes.jpg)

Close up: a small black hole bending the light behind it, a star cluster, and a comet:

<p>
<img src="docs/media/closeup-black-hole.png" alt="A small black hole with a thin lensed ring and an accretion disc" height="260">
<img src="docs/media/closeup-star-cluster.png" alt="A loose star cluster over faint nebula" height="260">
<img src="docs/media/closeup-comet.png" alt="A comet with a long violet tail" height="260">
</p>

## How it works

- `package/contents/shaders/adrift.frag` is compiled twice. The nebula pass (domain-warped
  fractal noise) renders at quarter resolution into a half-float texture. The sky pass
  adds three parallax layers of twinkling stars at full resolution, then tone-maps and dithers.
- Each pixel is computed from its position on the whole desktop, so monitors line up.
- `package/contents/ui/main.qml` turns the wall clock into drift offsets. Each layer's heading
  turns by a random amount every 30 minutes by default, blending smoothly. Positions are an
  exact, deterministic function of time and the settings, so every monitor and every
  restart agrees.
- Everything tiles every 38,400 px, and offsets are wrapped to that, so float precision
  never runs out.
- It redraws 5 times a second by default.
- It pauses any monitor that's covered, depending on the pause settings:
  - by a fullscreen window
  - by a maximized window
  - by windows that together cover it, apart from strips at most 4 px wide (at the edges or
    between windows). The check is exact: every window edge splits the monitor into cells,
    and every cell must be under some window. Any wider visible strip keeps the sky moving,
    so nothing freezes on screen (OLED).
- `package/contents/ui/Adrift.js` holds the built-in palettes, the background presets and helpers
  shared by the wallpaper and its settings page, including the rotation timing that both
  use, so the settings page's "showing now" line matches the screen.
- The palettes in use reach the shader as a tiny texture: one row per palette, five texels
  per row. Mix mode splits the sky into Voronoi regions. Each region picks a palette at
  random, and a border only ever blends two palettes.
- The nebula pass stores cloud density in its texture's alpha. The sky pass uses that to
  place the nebula stars, which drift with the nebula so they stay in their cloud.
- Nothing on screen stays still: every element drifts with a layer, including novas, which
  move with the middle stars for their whole life.
- Effects:
  - **Dust lanes and glowing pockets** are extra noise fields in the nebula pass. Dust uses
    the clouds' swirled coordinates, so it winds with them.
  - **Galaxies, star clusters and black holes** are sparse objects on large cells, so they
    tile and line up across monitors like the stars. Galaxies turn a whole number of times a
    day on a day clock.
  - **Galaxies come in three kinds:** spiral, elliptical and lenticular.
    - A galaxy's kind is picked from a fixed weighted table, so switching one kind off
      leaves the others unchanged.
    - Each spiral has its own arm fullness, from a few thin arms to broad arms filling the
      disc. The setting shifts that range.
    - Pink knots are small dots on a fine grid in the galaxy's own frame, kept on the arms
      and inside the disc.
  - **Black holes** lens what's behind them by moving the sampling point (the thin-lens
    equation). Near monitor edges the nebula's lens shift fades out, because each monitor
    only has its own nebula texture.
  - **Comets and novas** are scheduled in `main.qml` from the wall clock in fixed slots,
    with deterministic random numbers per slot. Slots are long enough that at most 2 comets
    and 3 novas can ever overlap, so they always fit the shader's uniform slots.
  - **Effect colours** come from the same palette texture: the nebula's rows first, then
    every palette. Colour codes are -1 natural, -2 a random palette per object, or a row.

## Burn-in

Adrift was made for OLED monitors. Nothing it draws stays in one place: every star, cloud,
galaxy and event drifts with a layer, and pausing never leaves part of a monitor frozen.
That reduces the risk from the wallpaper itself. It does nothing about panels, docks or
windows that stay put.

## Known limitations

- On X11 with display scaling, the pause check and the alignment between monitors may be
  off, because window and screen positions use different units there. Wayland is fine.
- Plasma's software renderer (used when OpenGL fails to start) can't draw Adrift; the
  desktop shows a blank background instead.

## License

MIT. See [LICENSE](LICENSE).
