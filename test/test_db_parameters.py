# coding=utf-8
"""Test database connection parameters (no database required)."""

import picdb.persistence as persistence_module
from picdb.persistence import DBParameters, Persistence


def test_from_configuration_reads_nested_db_keys(monkeypatch):
    config = {'db.name': 'lib', 'db.user': 'me', 'db.port': 5433,
              'db.host': 'dbhost'}

    def fake_get_configuration(key, default=None):
        if key in config:
            return config[key]
        if default is None:
            raise KeyError(key)
        return default

    monkeypatch.setattr(persistence_module, 'get_configuration',
                        fake_get_configuration)

    params = DBParameters.from_configuration()

    assert (params.name, params.user, params.passwd, params.port,
            params.host) == ('lib', 'me', None, 5433, 'dbhost')


def _connect_options(monkeypatch, params):
    captured = {}
    monkeypatch.setattr(persistence_module.dbapi, 'connect',
                        lambda **kwargs: captured.update(kwargs))
    Persistence(params)
    return captured


def test_connect_without_password_or_host(monkeypatch):
    monkeypatch.delenv('PGPASSWORD', raising=False)

    options = _connect_options(monkeypatch,
                               DBParameters('lib', 'me', None, 5432))

    assert options == {'user': 'me', 'database': 'lib', 'port': 5432}


def test_connect_falls_back_to_pgpassword(monkeypatch):
    monkeypatch.setenv('PGPASSWORD', 'secret')

    options = _connect_options(
        monkeypatch, DBParameters('lib', 'me', None, 5432, 'dbhost'))

    assert options['password'] == 'secret'
    assert options['host'] == 'dbhost'


def test_explicit_password_wins_over_pgpassword(monkeypatch):
    monkeypatch.setenv('PGPASSWORD', 'secret')

    options = _connect_options(monkeypatch,
                               DBParameters('lib', 'me', 'given', 5432))

    assert options['password'] == 'given'
