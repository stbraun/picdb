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

Configuration
- App config: `picdb/resources/config_app.yaml`
- Logging config: `picdb/resources/config_log.yaml`

Database & scripts
- DB setup script: `scripts/setup_db.sql`
- Test DB reset: `test/cleardb.sql`

Running locally (recommended)
1. Create and activate a virtual environment:

   python3 -m venv .venv
   source .venv/bin/activate

2. Install dependencies (editable install recommended):

   pip install -e .

3. Run the app:

   python start_picdb.py

Tests
- Use Pipenv to install dependencies and run tests:

   pipenv install --dev
   pipenv run pytest -q && psql -U sb -d npix -p 5432 -f test/cleardb.sql
- When a test run touches the database, always follow it with:

   psql -U sb -d npix -p 5432 -f test/cleardb.sql

  The cleanup script removes `UT_*` fixtures from the join tables and then removes the generated `tags`, `pictures`, and `groups` rows so database-backed tests stay hermetic.
- Tests live under `test/`. Run an individual test file with:

   pipenv run pytest -q test/test_picture.py

Versioning
- PicDB uses `bumpversion` to manage release metadata updates.
- The repository tracks release version metadata in `setup.py`, `docs/source/conf.py`, `PicDB.spec`, and the `.bumpversion.cfg` source of truth (`current_version`).
- Typical workflow:

  ```bash
  bumpversion patch --tag
  # or bumpversion minor --tag
  # or bumpversion major --tag
  ```


Notes for assistants (Claude or similar)
- This repository is self-contained; prefer examining `picdb/` first.
- Start with `start_picdb.py` and `picdb/app.py` to understand runtime flow.
- Config and sample DB scripts are in `picdb/resources/` and `scripts/`.
- Tests provide good examples of expected behaviour for models and persistence.

Contact / Maintainer
- See `README.md` or `setup.py` for author metadata.

Database example entries
- The database schema is defined in `scripts/setup_db.sql`. Below are example SQL snippets showing how to insert common objects and link them together. These are intended as examples for psql or any SQL client against the `mypics` DB.

Sample inserts

-- Tags
INSERT INTO tags (identifier, description, parent) VALUES ('nature', 'Nature photos', NULL);
INSERT INTO tags (identifier, description, parent) VALUES ('landscape', 'Landscape photos', (SELECT id FROM tags WHERE identifier = 'nature'));

-- Pictures
INSERT INTO pictures (identifier, path, description) VALUES ('IMG_0001', '/path/to/IMG_0001.jpg', 'Sunset at the beach');
INSERT INTO pictures (identifier, path, description) VALUES ('IMG_0002', '/path/to/IMG_0002.jpg', 'Mountain view');

-- Groups
INSERT INTO groups (identifier, description, parent) VALUES ('vacation', 'Vacation photos', NULL);
INSERT INTO groups (identifier, description, parent) VALUES ('europe_trip', 'Europe 2020', (SELECT id FROM groups WHERE identifier = 'vacation'));

Linking entries

-- Link a picture to a tag
INSERT INTO picture2tag (picture, tag)
   VALUES ((SELECT id FROM pictures WHERE identifier = 'IMG_0001'), (SELECT id FROM tags WHERE identifier = 'nature'));

-- Link a picture to a group
INSERT INTO picture2group (picture, "group")
   VALUES ((SELECT id FROM pictures WHERE identifier = 'IMG_0001'), (SELECT id FROM groups WHERE identifier = 'vacation'));

-- Link a group to a tag
INSERT INTO group2tag ("group", tag)
   VALUES ((SELECT id FROM groups WHERE identifier = 'vacation'), (SELECT id FROM tags WHERE identifier = 'nature'));

Example queries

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
