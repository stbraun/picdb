#!/bin/sh
# Open the installed PicDB app on a database.
#
# Usage: swift/Scripts/open_picdb.sh [DATABASE] [more app options]
#    or: make open DB=name
#
# DATABASE defaults to mypics. Uses ~/Applications/PicDB.app (make install),
# else the build in swift/dist. Opens a new instance, so --db applies even
# if PicDB is already running with another database.

set -eu
db=${1:-mypics}
if [ "$#" -gt 0 ]; then shift; fi

app="$HOME/Applications/PicDB.app"
if [ ! -d "$app" ]; then
    app="$(cd "$(dirname "$0")/.." && pwd)/dist/PicDB.app"
fi
if [ ! -d "$app" ]; then
    echo "PicDB.app not found; run make install (or make app)" >&2
    exit 1
fi
exec open -n "$app" --args --db "$db" "$@"
