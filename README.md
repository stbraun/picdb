# PicDB

A simple image management tool for organizing pictures in a PostgreSQL-backed database.

PicDB is built with Python and provides a small GUI application along with helper scripts for assigning pictures to series and tags.

## Features

- image metadata persistence in PostgreSQL
- GUI built with `tkinter` / `ttk`
- helper script for batch assigning pictures to groups and tags
- support for building a macOS application bundle with PyInstaller
- picture preview with automatic EXIF orientation correction
- picture preview converts embedded ICC color profiles (e.g. Adobe RGB) to sRGB for correct on-screen colors
- Photoshop `.psd`/`.psb` preview support, including 16-bit images, via `psd-tools`
- resizable image-tab panes with draggable grid separators for filtering, image list, editor, and viewer

## Requirements

- Python 3.13
- PostgreSQL server and database access
- `Pillow`
- `psd-tools`
- `PyYAML`
- `py-postgresql`
- `psutil`
- `xutilities`
- `pipenv`
- `bumpversion`

## Installation

1. Clone the repository:

   ```bash
   git clone https://github.com/stbraun/picdb.git
   cd picdb
   ```

2. Install the package dependencies.

   Using pip:

   ```bash
   python3 -m pip install -r <(python3 - <<'PY'
import sys
print('\n'.join(['Pillow', 'psd-tools', 'PyYAML', 'py-postgresql', 'psutil', 'xutilities']))
PY
)
   ```

   Or using pipenv:

   ```bash
   pipenv install --dev
   ```

3. Install the PicDB package locally:

   ```bash
   python3 -m pip install -e .
   ```

## Configuration

Configuration files are stored under `picdb/resources/`:

- `config_app.yaml` — application configuration
- `config_log.yaml` — logging configuration

Database connection information is loaded from the configuration, but can be overridden on the command line for helper scripts.

## Usage

Start the main application:

```bash
python start_picdb.py
```

To import unregistered pictures, open the picture management view and choose
**find new pictures**. Select a folder and choose whether subfolders should be
searched. The search recognizes `.jpg`, `.jpeg`, `.png`, `.gif`, `.bmp`,
`.tif`, `.tiff`, `.webp`, `.heic`, `.heif`, `.psd`, and `.psb` files. Existing
database paths are skipped, and the **Max. number of records** filter limits
the number of candidates imported in one search. Files with duplicate paths or
content hashes are skipped by the normal picture persistence rules.

Assign pictures to groups and tags using the helper script:

```bash
python scripts/assign_pictures.py '<path-pattern>' --group 'Series Name' --tag 'Tag Name'
```

A separate helper script is also provided for launching the NPix environment:

```bash
./scripts/start_npix.sh
```

Options supported by `assign_pictures.py`:

- `--db` — database name
- `--user` — database user
- `--passwd` — database password
- `--port` — database port
- `-g/--group` — group/series name (repeatable)
- `-t/--tag` — tag name (repeatable)
- `-d/--dry_run` — list selected pictures without writing to the database
- `-v/--verbose` — verbose output

## Development

- Tests are located in the `test/` directory.
- The project uses `pytest`, `hypothesis`, `flake8`, and `pylint` for development.
- `bumpversion` is used to manage package version updates.
- Documentation is generated with Sphinx from `docs/source/`.
- Database-backed tests must be followed by:

  ```bash
  psql -U sb -d pictest -p 5432 -f test/cleardb.sql
  ```

  The cleanup script removes `UT_*` fixtures from the join tables first, then deletes the generated `tags`, `pictures`, and `groups` rows so the schema stays hermetic after database tests.

Build the docs:

```bash
sphinx-build -b html docs/source docs/build
```

## Versioning

PicDB maintains release version metadata in `setup.py`, `docs/source/conf.py`, `picdb/uistatus.py`, and `PicDB.spec`.
Use `bumpversion` to bump the version and commit the updated files:

```bash
bumpversion patch
# or bumpversion minor
# or bumpversion major
```

After bumping the version, create a Git tag that matches the new version number:

```bash
git tag -a v1.3.1 -m "Release v1.3.1"
git push --tags
```

## Packaging

The repository includes a PyInstaller spec file (`PicDB.spec`) for creating a macOS application bundle.

Build and packaging workflows are documented in `docs/source/project_setup.rst`.
Use the helper scripts to create the application bundle and documentation:

- `./builder.sh build` — build the macOS app bundle using PyInstaller
- `./builder.sh doc` — build source distribution and generate HTML documentation
- `./create_app.sh` — build the app from the current `PicDB.spec`
- `./create_app.sh -n` — generate a new PyInstaller spec file from `start_picdb.py`

Alternatively, use Paver commands if configured:

- `paver build`
- `paver build_app`
- `paver deploy`

## License

MIT License

## Project

- Repository: https://github.com/stbraun/picdb
- Author: Stefan Braun

## ER Diagram

The following Mermaid ER diagram shows the main database tables and relationships used by PicDB.

```mermaid
erDiagram
      PICTURES {
         INTEGER id PK
         TEXT identifier
         TEXT path
         TEXT description
      }
      TAGS {
         INTEGER id PK
         TEXT identifier
         TEXT description
         INTEGER parent FK
      }
      GROUPS {
         INTEGER id PK
         TEXT identifier
         TEXT description
         INTEGER parent FK
      }
      PICTURE2TAG {
         INTEGER picture FK
         INTEGER tag FK
      }
      PICTURE2GROUP {
         INTEGER picture FK
         INTEGER group FK
      }
      GROUP2TAG {
         INTEGER group FK
         INTEGER tag FK
      }

      PICTURES ||--o{ PICTURE2TAG : has
      TAGS ||--o{ PICTURE2TAG : tagged_by
      PICTURES ||--o{ PICTURE2GROUP : member_of
      GROUPS ||--o{ PICTURE2GROUP : contains
      GROUPS ||--o{ GROUP2TAG : has
      TAGS ||--o{ GROUP2TAG : tagged_by
      TAGS ||--o{ TAGS : parent_child
      GROUPS ||--o{ GROUPS : parent_child
```

   Rendered (static) ER diagram

   ![ER diagram](docs/db_er.svg)

   Detailed documentation

   - See [Database ER document](docs/db_er.md) for a rendered diagram, example SQL, and notes.
