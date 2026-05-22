#!/usr/bin/env bash
set -e

# Start PicDB using the project Pipenv environment and the npix database.
cd "$(dirname "$0")/.."
exec pipenv run python start_picdb.py --db npix --user sb --passwd sb --port 5432 "$@"
