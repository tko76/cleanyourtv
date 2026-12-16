# My TVs

One folder per TV, named for the TV. `tv.conf` holds its address, location, theme, debloat list and add-ons;
`tools`-style scripts and `update-launcher.sh` read it. `backup/` and `shots/` are gitignored (serials, Android IDs,
Wi-Fi names). All TVs have static IPs.

| Folder | Name | IP | Location | Model |
|---|---|---|---|---|
| `sony-65/` | Sony 65" | 10.44.0.96 | home | Sony BRAVIA 4K VH2, Google TV, Android 12 |
| `sony-75/` | Sony 75" | 10.44.0.87 | home | Sony BRAVIA 75" (uses the Sony 65" list) |
| `tcl-55/` | TCL 55" | 10.44.0.98 | home | TCL G03, Google TV, Android 11 |
| `chromecast-workshop/` | Chromecast Workshop | 10.44.0.88 | work | Chromecast with Google TV |
| `bells-drive-thru-menu/` | Bell's Drive-thru Menu Board | 192.168.12.79 | work | Sylvox menu board |
| `bells-middle-menu/` | Bell's Middle Menu Board | 192.168.12.188 | work | Sylvox menu board (shares the drive-thru list) |

Usage: `./update-launcher.sh --sony-65`, `--location home`, `--location work`, or no flag for all.
Add a TV: create `tvs/<slug>/tv.conf` (copy one) and a `debloat.txt`.
