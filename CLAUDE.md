CLAUDE — Repository Context

Repository: PicDB

Purpose
- PicDB is a lightweight Python project for managing and browsing a local picture database.

Quick facts
- Location: repository root (this file)
- Main package: `picdb/`
- Entry point(s): `start_picdb.py`
- Packaging: `setup.py`, `Pipfile`
- License: see `LICENSE.txt`

Key modules and responsibilities
- `picdb/app.py`: application startup and CLI/UI bootstrap
- `picdb/persistence.py`: persistence layer (DB access)
- `picdb/picture.py`, `picdb/pictureservices.py`: picture model and services
- `picdb/tag.py`, `picdb/tagservices.py`: tag model and services
- `picdb/cache.py`: caching utilities
- `picdb/u*` modules: UI screens and widgets (e.g., `uipictures.py`, `uistatus.py`)

Picture discovery/import
- `PictureManagement.find_new_pictures()` is the UI entry point for importing
   unregistered media from a selected folder.
- The workflow asks whether to recurse into subfolders, skips paths returned by
   `retrieve_all_picture_paths()`, hashes each candidate, and saves it through
   `save_picture()`.
- The filter pane's max-records value limits discovered candidates. Supported
   extensions are `.jpg`, `.jpeg`, `.png`, `.gif`, `.bmp`, `.tif`, `.tiff`,
   `.webp`, `.heic`, `.heif`, `.psd`, `.psb`, `.mp4`, `.mpg`, and `.mov`.

Configuration
- App config: `picdb/resources/config_app.yaml`
- Logging config: `picdb/resources/config_log.yaml`

Database & scripts
- DB setup script: `scripts/setup_db.sql`
- Test DB reset: `test/cleardb.sql`

The persistence layer provides `retrieve_all_picture_paths()` for bulk path
comparison during filesystem discovery. Keep this query path-only; do not
hydrate complete `Picture` objects or tags when checking whether files are
already registered.

Running locally (recommended)
1. Install dependencies with pipenv:

   pipenv install --dev

2. Run the app:

   pipenv run python start_picdb.py

Tests
- Use Pipenv to install dependencies and run tests:

   pipenv install --dev
   pipenv run pytest -q && psql -U sb -d pictest -p 5432 -f test/cleardb.sql
- When a test run touches the database, always follow it with:

   psql -U sb -d pictest -p 5432 -f test/cleardb.sql

  The cleanup script removes `UT_*` fixtures from the join tables and then removes the generated `tags`, `pictures`, and `groups` rows so database-backed tests stay hermetic.
- Tests live under `test/`. Run an individual test file with:

   pipenv run pytest -q test/test_picture.py

Versioning
- PicDB uses `bumpversion` to manage release metadata updates.
- The repository tracks release version metadata in `setup.py`, `docs/source/conf.py`, `PicDB.spec`, and the `.bumpversion.cfg` source of truth (`current_version`).
- Typical workflow:

  ```bash
  pipenv run bumpversion patch --tag
  # or pipenv run bumpversion minor --tag
  # or pipenv run bumpversion major --tag
  ```


Notes for assistants (Claude or similar)
- This repository is self-contained; prefer examining `picdb/` first.
- Start with `start_picdb.py` and `picdb/app.py` to understand runtime flow.
- Config and sample DB scripts are in `picdb/resources/` and `scripts/`.
- Tests provide good examples of expected behaviour for models and persistence.

Contact / Maintainer
- See `README.md` or `setup.py` for author metadata.

Database example entries
- The database schema is defined in `scripts/setup_db.sql`. Below are example SQL snippets showing how to insert common objects and link them together. These are intended as examples for psql or any SQL client against the database (e.g. `npix`).
- Always address objects and relationships by their numeric `id`; `identifier` is a display/search value and is not unique across a hierarchy.

Sample inserts

-- Tags
INSERT INTO tags (identifier, description, parent) VALUES ('nature', 'Nature photos', NULL) RETURNING id \gset tag_nature_
INSERT INTO tags (identifier, description, parent) VALUES ('landscape', 'Landscape photos', :'tag_nature_id') RETURNING id \gset tag_landscape_

-- Pictures
INSERT INTO pictures (identifier, path, description, hash) VALUES ('IMG_0001', '/path/to/IMG_0001.jpg', 'Sunset at the beach', 'a1b2c3d4e5f6...') RETURNING id \gset picture_0001_
INSERT INTO pictures (identifier, path, description, hash) VALUES ('IMG_0002', '/path/to/IMG_0002.jpg', 'Mountain view', 'f6e5d4c3b2a1...') RETURNING id \gset picture_0002_

-- Groups
INSERT INTO groups (identifier, description, parent) VALUES ('vacation', 'Vacation photos', NULL) RETURNING id \gset group_vacation_
INSERT INTO groups (identifier, description, parent) VALUES ('europe_trip', 'Europe 2020', :'group_vacation_id') RETURNING id \gset group_europe_trip_

Linking entries

-- Link a picture to a tag
INSERT INTO picture2tag (picture, tag)
   VALUES (:'picture_0001_id', :'tag_nature_id');

-- Link a picture to a group
INSERT INTO picture2group (picture, "group")
   VALUES (:'picture_0001_id', :'group_vacation_id');

-- Link a group to a tag
INSERT INTO group2tag ("group", tag)
   VALUES (:'group_vacation_id', :'tag_nature_id');

Example queries

The queries below use `identifier` only to search and display matching rows;
use the returned `id` values when passing objects to another query or join.

-- Find all pictures tagged with `nature`
SELECT p.id, p.identifier, p.path
FROM pictures p
JOIN picture2tag p2t ON p.id = p2t.picture
JOIN tags t ON p2t.tag = t.id
WHERE t.identifier = 'nature';

-- List pictures in the `vacation` group
SELECT p.id, p.identifier, p.path
FROM pictures p
JOIN picture2group p2g ON p.id = p2g.picture
JOIN groups g ON p2g."group" = g.id
WHERE g.identifier = 'vacation';

End of context
