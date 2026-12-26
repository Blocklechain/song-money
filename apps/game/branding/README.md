# Branding — app icon

**`logo.svg`** is the vector source of the app icon: a neon equalizer "beat peak"
on a deep indigo→black field (brand palette — violet `#7c3aed`, cyan `#06b6d4`,
magenta `#ec4899`). The peak silhouette doubles as a rising chart, a quiet nod to
the "money" side of song.money.

## Files
| File | Use |
|---|---|
| `logo.svg` | editable vector master — edit this, then re-render |
| `../icon.png` | 1024×1024 project icon (`config/icon` in `project.godot`); Godot's iOS exporter downscales it to every app-icon size on export, so the glow is preserved |
| `icons/icon-{40,58,60,80,87,120,180,1024}.png` | pre-rendered iOS sizes, straight from the vector (sharper than downscaling) if you ever assemble the `AppIcon.appiconset` by hand |
| `icons/icon-appstore-1024.png` | App Store marketing icon — **opaque, no alpha channel** (Apple requirement), flattened on `#05060f` |

## Re-render after editing `logo.svg`
```sh
rsvg-convert -w 1024 -h 1024 logo.svg -o ../icon.png
for s in 40 58 60 80 87 120 180 1024; do
  rsvg-convert -w $s -h $s logo.svg -o icons/icon-$s.png
done
magick icons/icon-1024.png -background "#05060f" -alpha remove -alpha off icons/icon-appstore-1024.png
```
Then `godot --headless --path apps/game --import` to regenerate `../icon.png.import`.
