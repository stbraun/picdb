---
name: picdb-testing
description: 'Run and write unit/integration tests for PicDB. Use when running pytest, writing test fixtures, testing persistence or database operations, setting up the pictest database, and resetting test database state.'
user-invocable: true
---

# PicDB Testing & Database Lifecycle

## When to Use
- Running unit or integration tests for PicDB.
- Writing new test cases in `test/`.
- Working with database-backed tests and test fixtures.

## Running Tests

Always use `pipenv` to execute tests in the configured virtual environment:

```bash
# Run all tests
pipenv run pytest -q

# Run an individual test file
pipenv run pytest -q test/test_picture.py
pipenv run pytest -q test/test_uimasterdata.py
```

## Test Database

- Database-backed tests use the dedicated `pictest` database. **Never point
  tests or cleanup scripts at `npix`**: it holds the real picture library.
- Only `test/test_persistence.py` uses the database. All other test files
  are DB-free (mocked or pure model tests).
- Create `pictest` from the schema script (skipping its `CREATE DATABASE`
  header), then apply any migrations:

```bash
createdb -U sb -p 5432 pictest
sed '1,/CONNECTION LIMIT = -1;/d' scripts/setup_db.sql | psql -U sb -d pictest -p 5432 -v ON_ERROR_STOP=1 -f -
```

## Hermetic Database Cleanup

1. **Fixture Naming**: Test records must use the `UT_` prefix (e.g. `UT_T_…`,
   `UT_G_…`, `UT_P_…`) to distinguish test fixtures from other data.
2. **Escaping**: `_` is a single-character wildcard in SQL `LIKE`. Cleanup
   predicates must use `LIKE 'UT\_%'`; a plain `'UT_%'` also matches names
   like `UTAH_2019`.
3. **Database Reset**: `test_persistence.py` runs `test/cleardb.sql` after
   every test method. Still run it after a test session, in particular after
   interrupted runs:

```bash
pipenv run pytest -q && psql -U sb -d pictest -p 5432 -f test/cleardb.sql
```

The cleanup script removes `UT_*` references from join tables (`picture2tag`,
`picture2group`, `group2tag`) first, then deletes `tags`, `pictures`, and
`groups` rows.

## Writing Persistence Tests

- Use the helpers in `TestPersistence`: `_new_tag_p(parent=…)`,
  `_new_grp_p(parent=…)`, `_new_pic_p()` create persistent fixtures with
  unique `UT_` names; the `_t` variants create transient objects.
- When testing cache behaviour, prime the cache (e.g. with
  `retrieve_picture_by_key`) before the mutation, then assert on the object
  retrieved afterwards.
- Compare results by `key` sets rather than object lists, so tests do not
  depend on ordering or on cache identity.

## Testing Tkinter UI Components

When testing UI components (e.g. `test/test_uimasterdata.py`,
`test/test_picture.py`):
- Create a hidden root window: `root = tk.Tk(); root.withdraw()`, and destroy
  it in `finally`.
- Build views without their full widget tree via
  `object.__new__(ViewClass)` and set only the attributes the method under
  test needs.
- Monkeypatch service functions on the **UI module** that imported them
  (e.g. `monkeypatch.setattr(uipictures_module, 'save_picture', fake)`),
  not on the service module, because UI modules use `from … import …`.
- Monkeypatch `filedialog`/`messagebox` functions to avoid blocking dialogs.

## Regression Tests

- For a bug fix, confirm the new test fails without the fix (e.g. stash or
  temporarily disable the change) before relying on it.
- Keep new test functions at module or class level; a `def` appended after a
  module-level test with class indentation ends up nested and never runs.
