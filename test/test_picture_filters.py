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
    assert '"description" LIKE' in prepared_stmt
    assert persistence.conn.args == ('%', '%')
