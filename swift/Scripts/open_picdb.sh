#!/bin/sh
# Open the Swift PicDB app on a database (replaces scripts/start_npix.sh).
#
# Usage: swift/Scripts/open_picdb.sh [DATABASE] [more app options]
#    or: make swift-open DB=name
#
# DATABASE defaults to npix. Uses ~/Applications/PicDB.app (make swift-install),
# else the build in swift/dist. Opens a new instance, so --db applies even
# if PicDB is already running with another database.

set -eu
db=${1:-npix}
if [ "$#" -gt 0 ]; then shift; fi

app="$HOME/Applications/PicDB.app"
if [ ! -d "$app" ]; then
    app="$(cd "$(dirname "$0")/.." && pwd)/dist/PicDB.app"
fi
if [ ! -d "$app" ]; then
    echo "PicDB.app not found; run make swift-install (or make swift-app)" >&2
    exit 1
fi
exec open -n "$app" --args --db "$db" "$@"
