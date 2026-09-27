---
name: picdb-testing
description: 'Run and write unit/integration tests for PicDB. Use when running pytest, writing test fixtures, testing persistence or database operations, and resetting test database state.'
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

## Hermetic Database Cleanup

When tests interact with the local PostgreSQL database (e.g. `test_persistence.py`, `test_picture.py`):

1. **Fixture Naming**: Test records must use the `UT_` prefix (e.g. `UT_tag`, `UT_group`, `UT_picture`) to distinguish test fixtures from user data.
2. **Database Reset**: Always execute `test/cleardb.sql` after running database-backed tests to prevent dirty state:

```bash
pipenv run pytest -q && psql -U sb -d pictest -p 5432 -f test/cleardb.sql
```

The cleanup script removes `UT_*` references from join tables (`picture2tag`, `picture2group`, `group2tag`) first, then deletes `tags`, `pictures`, and `groups` rows.

## Testing Tkinter UI Components

When testing UI components (e.g. `test/test_uimasterdata.py`):
- Create a hidden root window: `root = tk.Tk(); root.withdraw()`.
- Use monkeypatching for service calls and database queries to avoid GUI blocking and external DB dependencies.
