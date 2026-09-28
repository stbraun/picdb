#!/usr/bin/env python3
"""Populate SHA-256 hashes for pictures already stored in PicDB."""

import argparse
import sys

from picdb.config import get_configuration
from picdb.persistence import DBParameters, Persistence
from picdb.pictureservices import hash_picture


def parse_arguments(arguments):
    """Parse command-line arguments."""
    parser = argparse.ArgumentParser(
        description='Populate hashes for all pictures in a PicDB database.')
    parser.add_argument(
        'database', nargs='?', default=get_configuration('db.name'),
        help='database name (default: configured database)')
    parser.add_argument(
        '--user', default=get_configuration('db.user'),
        help='database user (default: configured user)')
    parser.add_argument(
        '--passwd', default=get_configuration('db.passwd', '') or None,
        help='database password (default: configured password, then '
             'PGPASSWORD)')
    parser.add_argument(
        '--host', default=get_configuration('db.host', '') or None,
        help='database host (default: configured host)')
    parser.add_argument(
        '--port', default=get_configuration('db.port'),
        help='database port (default: configured port)')
    return parser.parse_args(arguments)


def update_hashes(database):
    """Hash each referenced file and update its database row."""
    select = database.conn.prepare('SELECT id, path FROM pictures')
    update = database.conn.prepare(
        'UPDATE pictures SET hash=$1 WHERE id=$2')
    updated = 0
    missing = 0

    for picture_id, path in select():
        try:
            picture_hash = hash_picture(path)
        except (OSError, IOError) as error:
            print('Skipping {}: {}'.format(path, error), file=sys.stderr)
            missing += 1
            continue
        update(picture_hash, picture_id)
        updated += 1

    database.conn.commit()
    return updated, missing


def main(arguments=None):
    """Run the hash backfill."""
    args = parse_arguments(arguments or sys.argv[1:])
    database = Persistence(DBParameters(
        args.database, args.user, args.passwd, args.port, args.host))
    try:
        updated, missing = update_hashes(database)
    finally:
        database.close()
    print('{} pictures updated; {} files skipped.'.format(updated, missing))


if __name__ == '__main__':
    main()
