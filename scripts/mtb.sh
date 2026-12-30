#!/bin/sh
# Installs, upgrades, removes and reports on MacToolbox. The Makefile runs it:
#   scripts/mtb.sh install   <built app> <installed app>
#   scripts/mtb.sh uninstall <installed app>
#   scripts/mtb.sh status    <built app> <installed app>
set -eu

APP=MacToolbox
EXTENSION=Contents/PlugIns/FinderExtension.appex
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# Where older versions of the Makefile installed it.
OLD_DEST="$HOME/Applications/$APP.app"

plist() { /usr/libexec/PlistBuddy -c "Print $2" "$1/Contents/Info.plist" 2>/dev/null; }

# Like "0.1.0 (build 20261228.171230, da6e5cb)", or "none".
version() {
    if [ ! -d "$1" ]; then echo "none"; return; fi
    v=$(plist "$1" CFBundleShortVersionString || echo "?")
    b=$(plist "$1" CFBundleVersion || echo "?")
    c=$(plist "$1" MTBCommit || true)
    case "$c" in
        "" | dev | '$(MTB_COMMIT)') echo "$v (build $b)" ;;
        *) echo "$v (build $b, $c)" ;;
    esac
}

# Sorts as a version: "0.1.0.20261228.171230".
sort_key() { echo "$(plist "$1" CFBundleShortVersionString || echo 0).$(plist "$1" CFBundleVersion || echo 0)"; }

# Every copy of the app macOS knows about.
registered() {
    "$LSREGISTER" -dump 2>/dev/null | sed -n "s|^path: *\(.*/$APP\.app\) (0x[0-9a-f]*)\$|\1|p" | sort -u
}

# Makes macOS forget a copy, and its Finder extension.
forget() {
    pluginkit -r "$1/$EXTENSION" 2>/dev/null || true
    "$LSREGISTER" -u "$1" 2>/dev/null || true
}

app_of_pid() { ps -o args= -p "$1" | sed 's|/Contents/MacOS/.*||'; }

# Asks every running copy to quit, as Quit in its menu would, and waits.
quit_running() {
    pids=$(pgrep -x "$APP" || true)
    [ -n "$pids" ] || return 0
    for pid in $pids; do
        echo "Quitting:   $(version "$(app_of_pid "$pid")")  $(app_of_pid "$pid")"
        kill -TERM "$pid" 2>/dev/null || true
    done
    tries=0
    while pgrep -x "$APP" >/dev/null && [ $tries -lt 20 ]; do
        sleep 0.5
        tries=$((tries + 1))
    done
    if pgrep -x "$APP" >/dev/null; then
        echo "Still running after 10 seconds. Stopping it."
        pkill -9 -x "$APP" || true
        sleep 0.5
    fi
}

install() {
    new=$1
    dest=$2
    [ -d "$new" ] || { echo "No build at $new. Run make build." >&2; exit 1; }
    before=$(version "$dest")
    after=$(version "$new")
    echo "Installed:  $before"
    echo "New build:  $after"
    if [ -d "$dest" ]; then
        newest=$(printf '%s\n%s\n' "$(sort_key "$dest")" "$(sort_key "$new")" | sort -V | tail -1)
        if [ "$newest" != "$(sort_key "$new")" ]; then
            echo "Note: the installed copy is newer. Replacing it anyway."
        fi
    fi

    quit_running

    # Only one copy may be known to macOS, or Finder loads two extensions
    # and links from it may open the wrong copy.
    registered | while IFS= read -r path; do
        [ "$path" = "$dest" ] || forget "$path"
    done
    if [ -d "$OLD_DEST" ]; then
        forget "$OLD_DEST"
        rm -rf "$OLD_DEST"
    fi

    # The extension must be off while it's registered. If it's on, both
    # commands below make Finder load it, and every menu item shows twice.
    # Forgetting it stops the helper that runs now.
    extension_id=$(plist "$new/$EXTENSION" CFBundleIdentifier)
    pluginkit -e ignore -i "$extension_id" 2>/dev/null || true
    forget "$dest"

    rm -rf "$dest"
    ditto "$new" "$dest"
    "$LSREGISTER" -f "$dest"
    pluginkit -a "$dest/$EXTENSION"
    pluginkit -e use -i "$extension_id"
    open "$dest"

    if [ "$before" = "none" ]; then
        echo "Installed $APP $after in $dest"
    else
        echo "Upgraded $APP from $before to $after"
    fi
}

# Whether Access Notice still has macOS settings to put back.
notice_changed() { defaults read "$1" 2>/dev/null | grep -q '"access-indicator\.original'; }

# Only the app itself may change those settings, so it has to do this.
put_back_notice() {
    [ -d "$1" ] || return 0
    id=$(plist "$1" CFBundleIdentifier) || return 0
    notice_changed "$id" || return 0
    echo "Putting back macOS's keyboard and mouse notice"
    open -W -n -a "$1" --args --put-back-notice || true
    if notice_changed "$id"; then
        echo "That didn't work. Open $APP, turn Access Notice off, then run this again." >&2
        exit 1
    fi
}

uninstall() {
    dest=$1
    quit_running
    put_back_notice "$dest"
    forget "$dest"
    rm -rf "$dest"
    echo "Removed $dest. Settings stay in ~/Library/Application Support/$APP and the app's defaults."
}

status() {
    new=$1
    dest=$2
    echo "Installed:   $(version "$dest")  $dest"
    echo "Last build:  $(version "$new")  $new"
    echo "Running:"
    pids=$(pgrep -x "$APP" || true)
    [ -n "$pids" ] || echo "  none"
    for pid in $pids; do
        app=$(app_of_pid "$pid")
        line="  $(version "$app")  $app  (pid $pid)"
        # A copy replaced on disk after it started runs the old code.
        started=$(date -j -f "%a %b %d %T %Y" "$(ps -o lstart= -p "$pid")" +%s 2>/dev/null || echo 0)
        changed=$(stat -f %m "$app/Contents/MacOS/$APP" 2>/dev/null || echo 0)
        [ "$changed" -le "$started" ] || line="$line  older: replaced on disk after it started"
        echo "$line"
    done
    [ "$(echo "$pids" | wc -w)" -le 1 ] || echo "  More than one copy is running. Run make install, or quit all but one."
    echo "Known to macOS:"
    registered | sed 's/^/  /'
    echo "Finder extension (+ means on):"
    pluginkit -m -v -i "$(plist "$dest/$EXTENSION" CFBundleIdentifier || echo none)" 2>/dev/null | sed 's/^/  /'
}

command=${1:-}
[ $# -gt 0 ] && shift
case "$command" in
    install) install "$@" ;;
    uninstall) uninstall "$@" ;;
    status) status "$@" ;;
    *) echo "Usage: $0 install|uninstall|status ..." >&2; exit 2 ;;
esac
