# PicDB Development Guidelines

## Environment & Dependency Management
- Always use `pipenv` for running commands, testing, and scripts: `pipenv run python ...`, `pipenv run pytest ...`.
- Python version is 3.13.

## Testing & Database
- Run tests via `pipenv run pytest -q`.
- Follow database tests with cleanup: `psql -U sb -d pictest -p 5432 -f test/cleardb.sql`.
- Tests use the `pictest` database only; never run tests or cleanup against `npix` (the real library).
- Prefix test fixtures with `UT_`.
- See skill `picdb-testing` for testing details.

## UI Architecture
- UI components live in `picdb/ui*.py`.
- Treeviews inherit from `HierarchicalTreeView` or `FilteredTreeView` in `picdb/uimasterdata.py`.
- Dialogs for user confirmation should be placed near cursor using `_position_dialog_near_mouse()`.
- Image previews use `_open_image_for_display()` for EXIF orientation and ICC color profile handling.
- See skill `picdb-ui` for UI conventions.

## Persistence & Performance
- Database queries live in `picdb/persistence.py`.
- Always avoid N+1 queries when loading bulk items by using batch helpers (`_batch_tags_for_pictures`, `_batch_tags_for_groups`, `_batch_pictures_for_groups`).
- Maintain LRU cache consistency on entity mutations.
- Entity equality is key-based; `identifier` is only unique among siblings, so never compare or diff entities by name.
- Persistence rolls back and re-raises database errors; never show dialogs from `persistence.py`. Use `execute_in_transaction()` for multi-statement writes.
- Schema changes need both `scripts/setup_db.sql` and an idempotent `scripts/migrate_*.sql`.
- See skill `picdb-persistence` for persistence rules.

## Releases & Packaging
- Use `pipenv run bumpversion (patch|minor|major) --tag`.
- Build macOS app bundle with `./create_app.sh` or `./builder.sh build`.
- See skill `picdb-release` for release procedures.
