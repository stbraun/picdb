# coding=utf-8
"""Tests for picture filtering."""

import logging

from picdb.persistence import Persistence


class DummyConn(object):
    """Minimal connection stub for prepared statement inspection."""

    def __init__(self):
        self.prepared_statements = []
        self.args = None

    def prepare(self, stmt):
        self.prepared_statements.append(stmt)

        def executor(*args):
            self.args = args
            return []

        return executor


def test_retrieve_filtered_pictures_applies_path_and_description_filters():
    persistence = Persistence.__new__(Persistence)
    persistence.logger = logging.getLogger('picdb.db')
    persistence.conn = DummyConn()
    persistence._create_picture = lambda *row: row

    persistence.retrieve_filtered_pictures('%', '%', 5, [], [])

    prepared_stmt = persistence.conn.prepared_statements[-1]
    assert '"path" LIKE' in prepared_stmt
    assert 'COALESCE("description", \'\') LIKE' in prepared_stmt
    assert prepared_stmt.index('ORDER BY path') < prepared_stmt.index('LIMIT 5')
    assert persistence.conn.args == ('%', '%')


def test_retrieve_filtered_pictures_excludes_groups_and_tags():
    """Exclusion filters use IDs and apply to the base picture set."""
    persistence = Persistence.__new__(Persistence)
    persistence.logger = logging.getLogger('picdb.db')
    persistence.conn = DummyConn()
    persistence._create_picture = lambda *row: row

    class Entity:
        def __init__(self, key):
            self.key = key

    persistence.retrieve_filtered_pictures(
        '%', '%', 5, [Entity(11)], [Entity(21)],
        [Entity(31)], [Entity(41)])

    prepared_stmt = persistence.conn.prepared_statements[-1]
    assert 'p2g."group" IN' in prepared_stmt
    assert 'WHERE id = 31' in prepared_stmt
    assert 'p2t.tag IN' in prepared_stmt
    assert 'WHERE id = 41' in prepared_stmt
    assert 'picture2group.group=11' in prepared_stmt
    assert 'picture2tag.tag=21' in prepared_stmt
    assert prepared_stmt.index('p2g."group" IN') < prepared_stmt.index(
        'INTERSECT')
