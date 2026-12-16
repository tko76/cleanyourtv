# Add 3 new slides to sylvox-indoor's menu-display slideshow

## Context

sylvox-indoor (192.168.12.188, a Sylvox TV, `themes/sylvox-outdoor` theme + the `menu-display` addon per
`update-launcher.sh`'s `TV_REGISTRY`/`ADDON_MAP`) shows a full-screen slideshow from `/sdcard/Menu`
(`addons/menu-display`, package `io.github.tko76.menudisplay`). The TV already has some images there; add 3
new ones so they join the rotation. **sylvox-outdoor (192.168.12.79, "bells drive thru.jpg") is a different
TV and is explicitly out of scope — no step below may target `.79`.**

Access path (confirmed this session): this workstation has no direct route to the TV's LAN
(`adb connect 192.168.12.188:5555` from here times out); every TV command runs via
`ssh frigate-dvr '…'`, which has a working `adb` (platform-tools 34.0.5) and already reaches `.188` (currently
`unauthorized`) and `.79` (currently `device`, authorized — leave it alone).

New slide source files, confirmed with the user, on this workstation:
1. `/home/tko/Downloads/Cinnamon Cookie Crunch Dessert Duo-1.png` (1672×941)
2. `/home/tko/Downloads/Festive Holiday Eggnog Drink Poster-2.png` (1672×941)
3. `/home/tko/Downloads/Maple Pecan Bliss Dessert Trio-3.png` (1672×941)
in that order.

## Approach

### 1. Authorize ADB on sylvox-indoor (blocking, needs a person at that TV)

```bash
ssh frigate-dvr 'adb connect 192.168.12.188:5555; adb devices -l'
```

This re-sends the "Allow USB debugging?" popup to the indoor TV's screen if it isn't already showing. Have
whoever is at that TV, remote in hand, accept it (check "Always allow from this computer", then OK).
Re-run `ssh frigate-dvr 'adb devices -l'` until the line reads:

```
192.168.12.188:5555    device
```

not `unauthorized`. If no popup appears at all, Developer options > Network debugging (or Wireless
debugging) is off on that TV; have them turn it on first (same screen the Quick-start / `docs/REMOTE.md`
flow uses), then repeat the connect.

Every command below targets `-s 192.168.12.188:5555` only. Never substitute `.79`.

### 2. Inventory the current slideshow folder

```bash
ssh frigate-dvr 'adb -s 192.168.12.188:5555 shell ls -la /sdcard/Menu'
ssh frigate-dvr 'adb -s 192.168.12.188:5555 shell cat /sdcard/Menu/interval.txt'
ssh frigate-dvr 'adb -s 192.168.12.188:5555 shell pm list packages io.github.tko76.menudisplay'
```

Record the exact current filenames in `/sdcard/Menu`, in their current alphabetical order — call the count
`N` and the files `existing_1 .. existing_N` in that order. `interval.txt` is expected missing (10s/slide
default); leave it alone, not requested. `pm list packages` must print the package; if it doesn't, the addon
isn't installed on this unit — stop and flag it (do not improvise an install; that's the
`update-launcher.sh --sylvox-indoor` path and out of scope for this task unless asked).

### 3. Reserved-name check

`MenuActivity.findImages()` (`addons/menu-display/app/src/main/java/io/github/tko76/menudisplay/MenuActivity.java:156-171`)
first checks for exactly `display.jpg/.jpeg/.png/.webp` or `menu.jpg/.jpeg/.png/.webp`; if any exists it shows
**only** that one file forever and ignores every other file in the folder. If any `existing_i` from step 2 has
one of those names, it must be renamed away from that reserved name in step 4 (it becomes an ordinary numbered
slide) — otherwise the 3 new slides will be pushed but never shown.

### 4. Compute the renumbered filenames

For `i = 1..N` (existing files, current order) and the 3 new ones, build zero-padded, prefix-ordered names so
the alphabetical sort the app uses matches the intended order:

- Slugify each existing name: lowercase, replace every run of characters that is not `[a-z0-9]` with `-`,
  trim leading/trailing `-`, keep the original extension lowercased (`jpg`/`jpeg`/`png`/`webp`).
- Existing file `i` → `{i:02d}-{slug}.{ext}` (e.g. `01-bells-drive-thru.jpg` style, but for whatever
  `existing_i` actually is).
- New file 1 (Cinnamon Cookie Crunch Dessert Duo) → `{N+1:02d}-cinnamon-cookie-crunch-dessert-duo.png`
- New file 2 (Festive Holiday Eggnog Drink Poster) → `{N+2:02d}-festive-holiday-eggnog-drink-poster.png`
- New file 3 (Maple Pecan Bliss Dessert Trio) → `{N+3:02d}-maple-pecan-bliss-dessert-trio.png`

If two existing names slugify to the same string, append `-2`, `-3`, … before the extension on the later one
to avoid a collision.

Rename each existing file in place (no re-upload, just `mv`; quote paths — TV filenames may contain spaces):

```bash
ssh frigate-dvr 'adb -s 192.168.12.188:5555 shell mv "/sdcard/Menu/<existing_i>" "/sdcard/Menu/<NN-slug.ext>"'
```
one call per existing file, substituting the real name found in step 2.

### 5. Push the 3 new images

Copy them to `frigate-dvr` first (adb's own client runs there), under plain temp names to avoid
quoting the spaces through two shell layers (ssh + adb shell):

```bash
scp "/home/tko/Downloads/Cinnamon Cookie Crunch Dessert Duo-1.png" frigate-dvr:/tmp/menu-new-01.png
scp "/home/tko/Downloads/Festive Holiday Eggnog Drink Poster-2.png" frigate-dvr:/tmp/menu-new-02.png
scp "/home/tko/Downloads/Maple Pecan Bliss Dessert Trio-3.png" frigate-dvr:/tmp/menu-new-03.png
```

Push each to its computed target name from step 4 (`<N+1>`, `<N+2>`, `<N+3>` are the actual two-digit numbers
once `N` is known):

```bash
ssh frigate-dvr 'adb -s 192.168.12.188:5555 push /tmp/menu-new-01.png "/sdcard/Menu/<N+1>-cinnamon-cookie-crunch-dessert-duo.png"'
ssh frigate-dvr 'adb -s 192.168.12.188:5555 push /tmp/menu-new-02.png "/sdcard/Menu/<N+2>-festive-holiday-eggnog-drink-poster.png"'
ssh frigate-dvr 'adb -s 192.168.12.188:5555 push /tmp/menu-new-03.png "/sdcard/Menu/<N+3>-maple-pecan-bliss-dessert-trio.png"'
```

Clean up the temp copies:

```bash
ssh frigate-dvr 'rm -f /tmp/menu-new-01.png /tmp/menu-new-02.png /tmp/menu-new-03.png'
```

### 6. Reload the slideshow

The app only scans `/sdcard/Menu` in `onCreate()`, so it needs a fresh launch to pick up the new files.
Force-stop and relaunch it (lighter than power-cycling the whole TV; same effect since it re-triggers
`onCreate`'s folder scan):

```bash
ssh frigate-dvr 'adb -s 192.168.12.188:5555 shell am force-stop io.github.tko76.menudisplay'
ssh frigate-dvr 'adb -s 192.168.12.188:5555 shell am start -n io.github.tko76.menudisplay/.MenuActivity'
```

If the screen doesn't show the slideshow after this (e.g. it shows the launcher instead), power-cycle the TV
instead, per the addon's own doc comment, and recheck.

## Critical files & anchors

- `addons/menu-display/app/src/main/java/io/github/tko76/menudisplay/MenuActivity.java:118-185` —
  `findSource()`/`findImages()`: reserved single-image names, alphabetical slideshow ordering, `interval.txt`
  parsing. Governs steps 3–4.
- `update-launcher.sh:30-31,61-62` — confirms `sylvox-indoor` (192.168.12.188) runs `themes/sylvox-outdoor` +
  the `menu-display` addon, same as the outdoor unit being left alone.

## Verification

1. After step 1, `ssh frigate-dvr 'adb -s 192.168.12.188:5555 devices -l'` shows `device`, not `unauthorized`.
2. After step 5/6, confirm final folder: `ssh frigate-dvr 'adb -s 192.168.12.188:5555 shell ls -la /sdcard/Menu'`
   must list exactly `N + 3` image files, 2-digit-prefixed and in the intended order.
3. Visual proof the slideshow actually cycles through all `N + 3` slides in order: take a screenshot every
   ~12 seconds (the default interval is 10s) for `(N + 3) * 12` seconds, enough to see the loop wrap back to
   slide 1:
   ```bash
   ssh frigate-dvr 'adb -s 192.168.12.188:5555 exec-out screencap -p' > shot-01.png   # repeat, naming shot-02.png, shot-03.png, …
   ```
   Confirm the 3 new designs (cinnamon/eggnog/maple) each appear in one of the captures, in the expected slot,
   and that no capture shows a static single image stuck (which would mean step 3's reserved-name check was
   missed).

## Assumptions & contingencies

- `N` (current slide count on sylvox-indoor) is unknown until step 2; the renumbering algorithm in step 4
  computes it at execution time rather than assuming "3 or 4" as the user estimated.
- If `pm list packages io.github.tko76.menudisplay` in step 2 comes back empty, the addon isn't installed on
  this unit: stop there and report it rather than installing it as part of this task (that's
  `update-launcher.sh`'s job, a separate change).
- `interval.txt` is left absent (10s/slide default) — not requested; add one only if asked, as
  `echo <seconds> > /sdcard/Menu/interval.txt` pushed the same way as the images.
