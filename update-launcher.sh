#!/usr/bin/env bash
# update-launcher.sh
# Pulls the latest upstream cleanyourtv, rebases your customisations on top,
# builds via GitHub Actions, installs the launcher and any apps in APK_REGISTRY
# on one or more TVs.
#
# Usage (from ~/Projects/cleanyourtv):
#   ./update-launcher.sh                  — all TVs, skip apps already installed
#   ./update-launcher.sh --all            — same
#   ./update-launcher.sh --sony-65        — one TV by folder name (see tvs/README.md)
#   ./update-launcher.sh --sony-65 --tcl-55 — several
#   ./update-launcher.sh --update-apps    — re-install apps even if already present
#
# Adding a TV:  create tvs/<slug>/tv.conf (see tvs/README.md).
#   ./update-launcher.sh --location home   — every TV at that location
# Adding an app: add one line to APK_REGISTRY below, then list its name in APPS= in the TV's tv.conf.
#   Each TV installs only the apps named in its own APPS= (empty = none).
#
# Requirements: git, gh (GitHub CLI, logged in), adb, tools/venv set up.
set -euo pipefail
cd "$(dirname "$0")"

# ── TV registry ────────────────────────────────────────────────────────────────
# Read from tvs/<slug>/tv.conf (NAME, SLUG, IP, LOCATION, THEME, DEBLOAT, ADDONS, WIFI).
# TV_REGISTRY entries stay "slug:ip:theme" for the install code below.
TV_REGISTRY=()
declare -A TV_LOCATION
declare -A DEBLOAT_MAP
declare -A ADDON_MAP
declare -A APPS_MAP   # slug → space-separated APK_REGISTRY names to install on that TV
# Wi-Fi devices (WIFI=1) are deliberately left out of DEBLOAT_MAP: run their debloat by hand without FORCE so
# tools/disable.sh can preserve the setup-owned Wi-Fi network instead of dropping ADB.
for conf in tvs/*/tv.conf; do
    [ -f "$conf" ] || continue
    ( . "$conf" ) >/dev/null || { echo "bad $conf"; exit 1; }
    eval "$(. "$conf"; printf 'c_slug=%q c_ip=%q c_loc=%q c_theme=%q c_debloat=%q c_addons=%q c_wifi=%q' "$SLUG" "$IP" "$LOCATION" "$THEME" "$DEBLOAT" "$ADDONS" "$WIFI")"; c_apps=$(. "$conf"; printf %s "${APPS:-}")
    TV_REGISTRY+=("$c_slug:$c_ip:$c_theme")
    TV_LOCATION["$c_slug"]="$c_loc"
    ADDON_MAP["$c_slug"]="$c_addons"
    APPS_MAP["$c_slug"]="$c_apps"
    [ "$c_wifi" = 0 ] && [ -n "$c_debloat" ] && DEBLOAT_MAP["$c_slug"]="$c_debloat"
done

# ── APK registry ───────────────────────────────────────────────────────────────
# Format:  "name:package:source"
#
# source formats:
#   github:owner/repo               — latest GitHub release, first .apk asset
#   github:owner/repo:pattern       — latest release, asset whose name contains pattern
#   url:https://example.com/app.apk — direct download (curl)
#   file:~/path/to/app.apk          — local file (path expanded)
#
# Apps are skipped when already installed unless --update-apps is passed.
APK_REGISTRY=(
    "nuvio:com.nuvio.tv:github:NuvioMedia/NuvioTV:armeabi-v7a"
    "smarttube:org.smarttube.stable:github:yuliskov/SmartTube:universal"
    "janky:com.player.janky:github:jankyapp/jankyapp"
    "downloader:com.esaba.downloader:file:apps/com.esaba.downloader_2.0.4-ForGoogleAndroidDevices-75_4arch_7dpi_24lang_7abbda810f2e94eef1c2c9f3acf3ed24_apkmirror.com.apkm"
)
# ──────────────────────────────────────────────────────────────────────────────
FORK=tko76/cleanyourtv
BRANCH=main
PY=tools/venv/bin/python
UPDATE_APPS=0
RUN_DEBLOAT=0

# Parse arguments.
declare -A WANTED
declare -A WANTED_LOC
prev_arg=
WANT_ALL=1
for arg in "$@"; do
    if [ "$arg" = "--update-apps" ]; then
        UPDATE_APPS=1
    elif [ "$arg" = "--debloat" ]; then
        RUN_DEBLOAT=1
    elif [ "$arg" = "--all" ]; then
        WANT_ALL=1
    elif [ "$arg" = "--location" ]; then
        :
    elif [ "${prev_arg:-}" = "--location" ]; then
        WANTED_LOC["$arg"]=1
        WANT_ALL=0
    else
        WANTED["${arg#--}"]=1
        WANT_ALL=0
    fi
    prev_arg="$arg"
done

# Resolve target TVs.
TARGETS=()
for entry in "${TV_REGISTRY[@]}"; do
    name="${entry%%:*}"; rest="${entry#*:}"; ip="${rest%%:*}"; theme="${rest#*:}"
    if [ "$WANT_ALL" -eq 1 ] || [ "${WANTED[$name]+set}" = set ] || [ "${WANTED_LOC[${TV_LOCATION[$name]}]+set}" = set ]; then
        TARGETS+=("$name:$ip:$theme")
    fi
done

if [ ${#TARGETS[@]} -eq 0 ]; then
    echo "No matching TVs. Available:$(printf ' --%s' $(printf '%s\n' "${TV_REGISTRY[@]}" | cut -d: -f1))"
    exit 1
fi
echo "==> TVs: $(printf '%s ' "${TARGETS[@]}" | sed 's/:[^:]*:[^ ]*//g')"

# ── Git update ─────────────────────────────────────────────────────────────────
if ! git diff --quiet || ! git diff --cached --quiet; then
    echo "==> Committing local changes..."
    git add -A
    GIT_EDITOR=true git commit -m "Local update ($(date '+%Y-%m-%d'))"
fi

echo "==> Fetching upstream..."
git fetch origin

echo "==> Updating main with upstream changes..."
git checkout main
# Plain merge: conflicts stop here so upstream changes are never silently dropped.
if ! GIT_EDITOR=true git merge origin/main --no-edit; then
    echo "ERROR: merge conflict -Xours could not auto-resolve."
    echo "  git status && git add <file> && git merge --continue"
    echo "  git merge --abort    — start over"
    exit 1
fi

echo "==> Pushing to fork..."
git push fork main

# ── Build launcher ─────────────────────────────────────────────────────────────
echo "==> Waiting for GitHub Actions build..."
sleep 8
RUN_ID=$(gh run list --repo "$FORK" --workflow "Build APK" --limit 1 --json databaseId -q '.[0].databaseId')
echo "    Run $RUN_ID"
gh run watch --repo "$FORK" "$RUN_ID"
STATUS=$(gh run list --repo "$FORK" --workflow "Build APK" --limit 1 --json conclusion -q '.[0].conclusion')
if [ "$STATUS" != "success" ]; then
    echo "Build failed ($STATUS). Check: gh run view --repo $FORK $RUN_ID"
    exit 1
fi

TMPDIR=/tmp/launcher-update-$$
mkdir -p "$TMPDIR/launcher" "$TMPDIR/addons/sleep-timer" "$TMPDIR/addons/menu-display"
gh run download --repo "$FORK" "$RUN_ID" --name launcher-release --dir "$TMPDIR/launcher"
gh run download --repo "$FORK" "$RUN_ID" --name sleep-timer-release --dir "$TMPDIR/addons/sleep-timer"
gh run download --repo "$FORK" "$RUN_ID" --name menu-display-release --dir "$TMPDIR/addons/menu-display"

# ── Resolve APK sources ────────────────────────────────────────────────────────
# Downloads each APK once to TMPDIR; records the local path per registry name.
declare -A APK_PATHS   # name → local apk path
declare -A APK_PKGS    # name → package id

for entry in "${APK_REGISTRY[@]}"; do
    [[ "$entry" =~ ^[[:space:]]*# ]] && continue   # skip commented lines
    apk_name="${entry%%:*}"
    rest="${entry#*:}"
    apk_pkg="${rest%%:*}"
    apk_src="${rest#*:}"
    APK_PKGS["$apk_name"]="$apk_pkg"

    src_type="${apk_src%%:*}"
    src_val="${apk_src#*:}"

    dest="$TMPDIR/apps/${apk_name}.apk"
    mkdir -p "$TMPDIR/apps"

    case "$src_type" in
        github)
            owner_repo="${src_val%%:*}"
            pattern="${src_val#*:}"
            [ "$pattern" = "$src_val" ] && pattern=".apk"   # no pattern given
            echo "==> [app:$apk_name] Fetching latest release from github:$owner_repo (pattern: $pattern)..."
            dl_url=$(gh api "repos/$owner_repo/releases?per_page=1" \
                --jq ".[0].assets[] | select(.name | test(\"$(printf '%s' "$pattern" | sed 's/\./\\./g')\")) | .browser_download_url" \
                2>/dev/null | head -1 || true)
            if [ -z "$dl_url" ]; then
                echo "    WARNING: no matching asset found for $apk_name — skipping."
                continue
            fi
            curl -fsSL "$dl_url" -o "$dest"
            ;;
        url)
            echo "==> [app:$apk_name] Downloading from $src_val..."
            curl -fsSL "$src_val" -o "$dest"
            ;;
        file)
            # Relative paths resolve from repo root (the script cd's there at startup).
            local_path="${src_val/#\~/$HOME}"
            [[ "$local_path" != /* ]] && local_path="$(pwd)/$local_path"
            if [ ! -f "$local_path" ]; then
                echo "    WARNING: local file not found: $local_path — skipping $apk_name."
                continue
            fi
            # Unbundle .apkm/.apks (APKMirror bundles are zips containing base.apk)
            case "$local_path" in
                *.apkm|*.apks)
                    # A bundle is installed with install-multiple: base.apk alone has no native libraries
                    # (the app dies with UnsatisfiedLinkError). The ABI/density splits are chosen per TV below.
                    echo "==> [app:$apk_name] Unpacking bundle..."
                    dest="$TMPDIR/apps/${apk_name}.d"
                    mkdir -p "$dest"
                    unzip -qo "$local_path" -d "$dest"
                    ;;
                *)
                    cp "$local_path" "$dest"
                    ;;
            esac
            ;;
        *)
            echo "    WARNING: unknown source type '$src_type' for $apk_name — skipping."
            continue
            ;;
    esac
    APK_PATHS["$apk_name"]="$dest"
    echo "    [app:$apk_name] Ready."
done

# ── Install function ───────────────────────────────────────────────────────────
install_tv() {
    local name=$1 ip=$2 theme=$3

    echo ""
    echo "==> [$name] Connecting to $ip..."
    adb connect "$ip:5555" 2>/dev/null || true
    # If the TV shows unauthorized (stale daemon key), restart and reconnect once.
    if adb -s "$ip:5555" shell echo ok 2>&1 | grep -q "unauthorized"; then
        echo "    [$name] Restarting ADB daemon (stale key)..."
        adb kill-server
        sleep 2
        adb connect "$ip:5555" 2>/dev/null || true
    fi

    # Launcher — push then install
    echo "    [$name] Pushing launcher..."
    adb -s "$ip:5555" push "$TMPDIR/launcher/app-release.apk" /data/local/tmp/launcher.apk
    echo "    [$name] Installing launcher..."
    if adb -s "$ip:5555" shell pm install -r /data/local/tmp/launcher.apk 2>&1 | grep -q "Success"; then
        echo "    [$name] Launcher updated in-place."
    else
        echo "    [$name] Signature mismatch — uninstalling and reinstalling..."
        adb -s "$ip:5555" shell pm uninstall com.gathin.tvhome 2>/dev/null || true
        adb -s "$ip:5555" shell pm install /data/local/tmp/launcher.apk
        adb -s "$ip:5555" shell \
            "settings put secure enabled_accessibility_services com.gathin.tvhome/.HomeKeyService; \
             settings put secure accessibility_enabled 1"
        echo "    [$name] Launcher installed fresh."
    fi

    # Theme
    if [ -n "$theme" ]; then
        echo "    [$name] Applying theme: $theme"
        TV_HOST="$ip" tools/theme.sh "$theme"
    fi

    # Debloat
    if [ "$RUN_DEBLOAT" -eq 1 ]; then
        debloat_list="${DEBLOAT_MAP[$name]+${DEBLOAT_MAP[$name]}}"
        if [ -n "$debloat_list" ] && [ -f "$debloat_list" ]; then
            echo "    [$name] Running debloat: $debloat_list"
            FORCE_SETUPWRAITH=1 TV_HOST="$ip" tools/disable.sh "$debloat_list"
        else
            echo "    [$name] No debloat list configured — skipping (add to DEBLOAT_MAP)."
        fi
    fi

    # Disable package verification for sideloaded APKs, restore when done.
    adb -s "$ip:5555" shell settings put global verifier_verify_adb_installs 0 2>/dev/null || true

    # Per-TV launcher add-ons.
    addon="${ADDON_MAP[$name]+${ADDON_MAP[$name]}}"
    for addon_name in $addon; do
    if [ "$addon_name" = "sleep-timer" ]; then
        pkg="io.github.luyzfernando08.sleeptimer"
        svc="$pkg/$pkg.SleepService"
        echo "    [$name] Installing Sleep Timer schedule module..."
        adb -s "$ip:5555" push "$TMPDIR/addons/sleep-timer/app-release.apk" /data/local/tmp/sleeptimer.apk
        install_out=$(adb -s "$ip:5555" shell pm install -r /data/local/tmp/sleeptimer.apk 2>&1 || true)
        if echo "$install_out" | grep -q "Success"; then
            echo "    [$name] Sleep Timer installed."
        else
            echo "    [$name] WARNING: Sleep Timer update failed: $install_out"
        fi
        if adb -s "$ip:5555" shell pm list packages "$pkg" | grep -q "^package:$pkg$"; then
            adb -s "$ip:5555" shell "s=\$(settings get secure enabled_accessibility_services); case :\$s: in *:$svc:*) ;; *) if [ -z \"\$s\" ] || [ \"\$s\" = null ]; then s=$svc; else s=\$s:$svc; fi; settings put secure enabled_accessibility_services \$s;; esac; settings put secure accessibility_enabled 1"
            adb -s "$ip:5555" shell appops set "$pkg" SYSTEM_ALERT_WINDOW allow 2>/dev/null || true
            adb -s "$ip:5555" shell appops set "$pkg" SCHEDULE_EXACT_ALARM allow 2>/dev/null || true
            adb -s "$ip:5555" shell appops set "$pkg" AUTO_START allow 2>/dev/null || true
            adb -s "$ip:5555" shell appops set "$pkg" APP_AUTO_START allow 2>/dev/null || true
            adb -s "$ip:5555" shell appops write-settings 2>/dev/null || true
        fi
    fi
    if [ "$addon_name" = "menu-display" ]; then
        pkg="io.github.tko76.menudisplay"
        echo "    [$name] Installing Menu Display..."
        adb -s "$ip:5555" push "$TMPDIR/addons/menu-display/app-release.apk" /data/local/tmp/menudisplay.apk
        install_out=$(adb -s "$ip:5555" shell pm install -r /data/local/tmp/menudisplay.apk 2>&1 || true)
        if echo "$install_out" | grep -q "Success"; then
            echo "    [$name] Menu Display installed."
        else
            echo "    [$name] WARNING: Menu Display update failed: $install_out"
        fi
        # Grant file access to USB storage volumes and background-launch permission.
        adb -s "$ip:5555" shell appops set "$pkg" MANAGE_EXTERNAL_STORAGE allow 2>/dev/null || true
        adb -s "$ip:5555" shell appops set "$pkg" READ_MEDIA_IMAGES allow 2>/dev/null || true
        # SYSTEM_ALERT_WINDOW is the Android 12+ BAL exception that lets BootReceiver startActivity().
        adb -s "$ip:5555" shell appops set "$pkg" SYSTEM_ALERT_WINDOW allow 2>/dev/null || true
        adb -s "$ip:5555" shell appops write-settings 2>/dev/null || true
        # Android marks a freshly-installed package as "stopped" until it is launched once from the
        # UI. BOOT_COMPLETED is not delivered to stopped apps, so clear the flag now by launching
        # and immediately backing out — this must happen AFTER every install.
        adb -s "$ip:5555" shell am start -n "$pkg/.MenuActivity" 2>/dev/null || true
        sleep 2
        adb -s "$ip:5555" shell input keyevent KEYCODE_BACK 2>/dev/null || true
    fi
    done

    # Apps
    for apk_name in "${!APK_PATHS[@]}"; do
        case " ${APPS_MAP[$name]:-} " in *" $apk_name "*) ;; *) continue ;; esac
        local_apk="${APK_PATHS[$apk_name]}"
        pkg="${APK_PKGS[$apk_name]}"

        already=$(adb -s "$ip:5555" shell pm list packages "$pkg" 2>/dev/null | grep -c "^package:$pkg$" || true)
        if [ "$already" -gt 0 ] && [ "$UPDATE_APPS" -eq 0 ]; then
            echo "    [$name] $apk_name already installed — skipping (use --update-apps to reinstall)."
            continue
        fi

        echo "    [$name] Installing $apk_name ($pkg)..."
        if [ -d "$local_apk" ]; then
            abi=$(adb -s "$ip:5555" shell getprop ro.product.cpu.abilist | tr -d '\r' | cut -d, -f1 | tr - _)
            dens=$(adb -s "$ip:5555" shell wm density | grep -o '[0-9]*$' | tail -1)
            if   [ "$dens" -ge 560 ]; then bucket=xxxhdpi; elif [ "$dens" -ge 400 ]; then bucket=xxhdpi
            elif [ "$dens" -ge 280 ]; then bucket=xhdpi;   elif [ "$dens" -ge 200 ]; then bucket=hdpi; else bucket=mdpi; fi
            splits=("$local_apk/base.apk")
            for part in "$abi" "$bucket" en; do
                [ -f "$local_apk/split_config.$part.apk" ] && splits+=("$local_apk/split_config.$part.apk")
            done
            adb -s "$ip:5555" install-multiple -r "${splits[@]}" && \
                echo "    [$name] $apk_name installed." || \
                echo "    [$name] WARNING: $apk_name install failed."
            continue
        fi
        adb -s "$ip:5555" push "$local_apk" "/data/local/tmp/${apk_name}.apk"
        adb -s "$ip:5555" shell pm install -r "/data/local/tmp/${apk_name}.apk" && \
            echo "    [$name] $apk_name installed." || \
            echo "    [$name] WARNING: $apk_name install failed."
    done
    adb -s "$ip:5555" shell settings put global verifier_verify_adb_installs 1 2>/dev/null || true
}

for target in "${TARGETS[@]}"; do
    name="${target%%:*}"; rest="${target#*:}"; ip="${rest%%:*}"; theme="${rest#*:}"
    install_tv "$name" "$ip" "$theme"
done

rm -rf "$TMPDIR"
echo ""
echo "Done."
