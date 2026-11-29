# coding=utf-8
"""
Persistence.
"""
# Copyright (c) 2015 Stefan Braun
#
# Permission is hereby granted, free of charge, to any person obtaining a
# copy of this software and
# associated documentation files (the "Software"), to deal in the Software
# without restriction,
# including without limitation the rights to use, copy, modify, merge,
# publish, distribute,
# sublicense, and/or sell copies of the Software, and to permit persons to
# whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in
#  all copies or
# substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
#  IMPLIED,
# INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
# FOR A PARTICULAR PURPOSE
# AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
#  LIABLE FOR ANY CLAIM,
# DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
# OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
# THE SOFTWARE.

import logging
import os
from collections import defaultdict

import postgresql.driver.dbapi20 as dbapi
from postgresql.exceptions import UniqueError

from .cache import LRUCache
from .config import get_configuration
from .group import Group
from .picture import Picture
from .tag import Tag

_TAG_CACHE = LRUCache(get_configuration('cache.tags', 1000))
_PICTURE_CACHE = LRUCache(get_configuration('cache.pictures', 20000))
_GROUP_CACHE = LRUCache(get_configuration('cache.groups', 1000))

# This module global variable will hold the Persistence instance.
_DB = None


class UnknownEntityException(Exception):
    """Raised if requested entity does not exist."""


class HasChildrenException(Exception):
    """Raised if an entity with children shall be deleted."""


class HierarchyException(Exception):
    """Raised if a parent change would create a cycle in a hierarchy."""


class DuplicateException(Exception):
    """Raised if duplicate objects shall be persisted."""

    def __init__(self, duplicate, caused_by=None):
        """Initialize exception.

        :param duplicate: duplicate item.
        :param caused_by: the exception causing this one.
        """
        super().__init__(self)
        self.duplicate = duplicate
        self.caused_by = caused_by


class DBParameters:
    """Parameters describing database."""

    def __init__(self, db_name, db_user, db_passwd, db_port, db_host=None):
        """Initialize parameters.

        A password of None falls back to the PGPASSWORD environment
        variable, or connects without one (e.g. trust authentication).
        A host of None uses the driver default (localhost).
        """
        self.name = db_name
        self.user = db_user
        self.passwd = db_passwd
        self.port = db_port
        self.host = db_host

    @classmethod
    def from_configuration(cls):
        """Create parameter instance based on configuration."""
        name = get_configuration('db.name')
        user = get_configuration('db.user')
        passwd = get_configuration('db.passwd', '') or None
        port = get_configuration('db.port')
        host = get_configuration('db.host', '') or None
        return DBParameters(name, user, passwd, port, host)


def db_params():
    """Provide database parameters.

    :return: parameters.
    :rtype: DBParameters
    """
    if _DB is None:
        return None
    return _DB.db_params


def create_db(db_=None):
    """Set the database to use.

    :param db_: parameters or None to use configuration.
    :type db_: DBParameters
    :return: persistence instance.
    :rtype: Persistence
    """
    global _DB
    if db_ is None:
        db_ = DBParameters.from_configuration()
    _DB = Persistence(db_)


def get_db():
    """Get connected persistence instance."""
    if _DB is None:
        # use configured database.
        create_db()
    return _DB


def clear_caches():
    """Clear all persistence caches."""
    if _DB is not None:
        _TAG_CACHE.clear()
        _PICTURE_CACHE.clear()
        _GROUP_CACHE.clear()


class Persistence:
    """Implementation of persistence."""

    def __init__(self, db_parameters):
        """Initialize persistence mechanism.

        :param db_parameters: database parameters.
        :type db_parameters: DBParameters
        """
        self.logger = logging.getLogger('picdb.db')
        self.db_params = db_parameters
        self.conn = None
        self.connect()

    def connect(self):
        """Connect to database."""
        self.logger.debug('connecting to database ...')
        options = {'user': self.db_params.user,
                   'database': self.db_params.name,
                   'port': self.db_params.port}
        password = self.db_params.passwd or os.environ.get('PGPASSWORD')
        if password:
            options['password'] = password
        if self.db_params.host:
            options['host'] = self.db_params.host
        self.conn = dbapi.connect(**options)

    def close(self):
        """Close database."""
        self.conn.close()
        self.logger.debug('database connection closed.')

    def execute_sql(self, stmt_, *args):
        """Execute the given SQL statement with arguments in its own
        transaction.

        Errors are rolled back and re-raised; reporting them is up to the
        caller (the UI installs a global Tk error handler).
        """
        return self.execute_in_transaction([(stmt_, args)])[0]

    def execute_in_transaction(self, statements):
        """Execute several SQL statements atomically.

        :param statements: pairs of SQL statement and argument tuple.
        :type statements: [(str, tuple)]
        :return: results of the statements in given order.
        :rtype: list
        """
        try:
            results = [self.conn.prepare(stmt)(*args)
                       for stmt, args in statements]
            self.conn.commit()
            return results
        except UniqueError:
            self.conn.rollback()
            self.logger.debug('duplicate: %s', statements)
            raise
        except Exception:
            self.conn.rollback()
            self.logger.exception('database error: %s', statements)
            raise

    # -------- group related

    def add_group(self, group):
        """Add a new group.

        :param group: the group to add
        :type group: Group
        """
        self.logger.debug("Add group to DB: %s", group.name)
        stmt = '''INSERT INTO groups (identifier, description, parent)
        VALUES ($1, $2, $3) RETURNING id'''
        parent = group.parent.key if group.parent is not None else None
        try:
            result = self.execute_sql(stmt, group.name, group.description, parent)
            if result:
                group.key = result[0][0]
        except UniqueError as uq_err:
            raise DuplicateException(group, uq_err)

    def update_group(self, series):
        """Update group record."""
        self.logger.debug("Update series: %s", series.name)
        stmt = "UPDATE groups SET identifier=$1, description=$2, " \
               "parent=$3 " \
               "WHERE id=$4"
        parent = series.parent.key if series.parent is not None else None
        reparent_stmts, _, ancestor_keys = self._reparent_assignments(
            series.key, parent, 'groups', 'picture2group', 'picture',
            '"group"')
        try:
            self.execute_in_transaction(
                [(stmt, (series.name, series.description, parent,
                         series.key))]
                + reparent_stmts)
        except UniqueError as uq_err:
            raise DuplicateException(series, uq_err)
        _GROUP_CACHE.remove(series.key)
        # Old and new ancestors gained or lost pictures.
        for group_key in ancestor_keys:
            _GROUP_CACHE.remove(group_key)

    def delete_group(self, group_):
        """Delete group and picture and tag assignments.

        :raises HasChildrenException: if the group still has child groups.
        """
        stmt_children = 'SELECT count(*) FROM groups WHERE parent=$1'
        if self.conn.prepare(stmt_children).first(group_.key):
            raise HasChildrenException(
                'Group "{}" has child groups. Delete or unlink them '
                'first.'.format(group_.name))
        stmt_pics = """DELETE FROM picture2group WHERE "group"=$1"""
        stmt_tags = """DELETE FROM group2tag WHERE "group"=$1"""
        stmt_grp = "DELETE FROM groups WHERE id=$1"
        self.execute_in_transaction([(stmt_pics, (group_.key,)),
                                     (stmt_tags, (group_.key,)),
                                     (stmt_grp, (group_.key,))])
        _GROUP_CACHE.remove(group_.key)

    @staticmethod
    def _ancestor_keys(entity):
        """Return an entity key and its parent keys without duplicates."""
        keys = []
        seen_keys = set()
        current = entity
        while current is not None and current.key not in seen_keys:
            keys.append(current.key)
            seen_keys.add(current.key)
            current = current.parent
        return keys

    def _parent_keys(self, table):
        """Return the parent key for every hierarchical entity."""
        stmt = 'SELECT id, parent FROM {}'.format(table)
        return dict(self.conn.prepare(stmt)())

    @staticmethod
    def _has_ancestor(key, ancestor_key, parent_keys):
        """Return whether an entity has the specified ancestor."""
        current_key = key
        seen_keys = set()
        while current_key not in seen_keys:
            seen_keys.add(current_key)
            current_key = parent_keys.get(current_key)
            if current_key == ancestor_key:
                return True
            if current_key is None:
                return False
        return False

    @staticmethod
    def _hierarchy_keys_to_remove(key, parent_keys, assigned_keys):
        """Return assigned descendants and no-longer-needed ancestors."""
        children_by_parent = defaultdict(list)
        for child_key, parent_key in parent_keys.items():
            if parent_key is not None:
                children_by_parent[parent_key].append(child_key)

        keys_to_remove = set()
        stack = [key]
        while stack:
            current_key = stack.pop()
            if current_key in keys_to_remove:
                continue
            keys_to_remove.add(current_key)
            stack.extend(children_by_parent.get(current_key, []))

        remaining_keys = assigned_keys.difference(keys_to_remove)
        current_key = key
        seen_keys = set()
        while current_key not in seen_keys:
            seen_keys.add(current_key)
            parent_key = parent_keys.get(current_key)
            if parent_key is None:
                break
            if any(Persistence._has_ancestor(other_key, parent_key, parent_keys)
                   for other_key in remaining_keys):
                break
            keys_to_remove.add(parent_key)
            current_key = parent_key
        return keys_to_remove.intersection(assigned_keys)

    @staticmethod
    def _ancestor_chain(key, parent_keys):
        """Return key and its ancestors, nearest first, without cycles."""
        chain = []
        while key is not None and key not in chain:
            chain.append(key)
            key = parent_keys.get(key)
        return chain

    @staticmethod
    def _closure(keys, parent_keys):
        """Return keys together with all their ancestors."""
        result = set()
        for key in keys:
            result.update(Persistence._ancestor_chain(key, parent_keys))
        return result

    @staticmethod
    def _subtree(keys, parent_keys):
        """Return keys together with all their descendants."""
        children_by_parent = defaultdict(list)
        for child_key, parent_key in parent_keys.items():
            if parent_key is not None:
                children_by_parent[parent_key].append(child_key)
        result = set()
        stack = list(keys)
        while stack:
            current_key = stack.pop()
            if current_key in result:
                continue
            result.add(current_key)
            stack.extend(children_by_parent.get(current_key, []))
        return result

    def _set_assignments(self, join_table, owner_col, member_col, owner_key,
                         member_keys):
        """Make the owner's rows in join_table exactly member_keys.

        Runs in one transaction. Callers pass the complete set, implied
        ancestors included.

        :return: member keys that were removed.
        :rtype: set
        """
        keys = sorted(member_keys)
        delete = ('DELETE FROM {join} WHERE {owner}=$1 AND NOT '
                  '({member} = ANY($2::int[])) RETURNING {member}').format(
                      join=join_table, owner=owner_col, member=member_col)
        insert = ('INSERT INTO {join} ({owner}, {member}) '
                  'SELECT $1::int, unnest($2::int[]) '
                  'ON CONFLICT DO NOTHING').format(
                      join=join_table, owner=owner_col, member=member_col)
        removed_rows, _ = self.execute_in_transaction(
            [(delete, (owner_key, keys)), (insert, (owner_key, keys))])
        return {row[0] for row in removed_rows}

    def _reparent_assignments(self, key, new_parent_key, table, join_table,
                              owner_col, member_col):
        """Build statements keeping join_table consistent with a parent change.

        Assignments imply the complete ancestor chain, so when the entity
        ``key`` of the hierarchical ``table`` moves to ``new_parent_key``,
        every owner assigned to it gains the new ancestors, and old ancestors
        are removed unless another assignment of that owner still requires
        them (same rule as removing an assignment).

        :return: statements to execute together with the parent update, the
            affected owner keys, and the old and new ancestor keys.
        :rtype: ([(str, tuple)], set, set)
        :raises HierarchyException: if new_parent_key is key or one of its
            descendants.
        """
        parent_keys = self._parent_keys(table)
        old_parent_key = parent_keys.get(key)
        if old_parent_key == new_parent_key:
            return [], set(), set()
        if new_parent_key is not None and (
                new_parent_key == key or
                self._has_ancestor(new_parent_key, key, parent_keys)):
            raise HierarchyException(
                'Cannot move an entry below itself or one of its '
                'descendants.')
        old_ancestors = self._ancestor_chain(old_parent_key, parent_keys)
        moved_parent_keys = dict(parent_keys)
        moved_parent_keys[key] = new_parent_key
        new_ancestors = self._ancestor_chain(new_parent_key,
                                             moved_parent_keys)

        stmt = ('SELECT {owner}, {member} FROM {join} WHERE {owner} IN '
                '(SELECT {owner} FROM {join} WHERE {member}=$1)').format(
                    owner=owner_col, member=member_col, join=join_table)
        assigned = defaultdict(set)
        for owner_key, member_key in self.conn.prepare(stmt)(key):
            assigned[owner_key].add(member_key)

        to_add, to_remove = [], []
        for owner_key, member_keys in assigned.items():
            for ancestor_key in new_ancestors:
                if ancestor_key not in member_keys:
                    to_add.append((owner_key, ancestor_key))
                    member_keys.add(ancestor_key)
            for ancestor_key in old_ancestors:
                if ancestor_key in new_ancestors:
                    break  # shared ancestors are still required
                if ancestor_key not in member_keys:
                    continue
                if any(self._has_ancestor(other_key, ancestor_key,
                                          moved_parent_keys)
                       for other_key in member_keys
                       if other_key != ancestor_key):
                    break  # still required, and so are its ancestors
                to_remove.append((owner_key, ancestor_key))
                member_keys.discard(ancestor_key)

        statements = []
        if to_add:
            statements.append((
                'INSERT INTO {join} ({owner}, {member}) '
                'SELECT * FROM unnest($1::int[], $2::int[]) '
                'ON CONFLICT DO NOTHING'.format(
                    join=join_table, owner=owner_col, member=member_col),
                ([o for o, _ in to_add], [m for _, m in to_add])))
        if to_remove:
            statements.append((
                'DELETE FROM {join} WHERE ({owner}, {member}) IN '
                '(SELECT * FROM unnest($1::int[], $2::int[]))'.format(
                    join=join_table, owner=owner_col, member=member_col),
                ([o for o, _ in to_remove], [m for _, m in to_remove])))
        return (statements, set(assigned),
                set(old_ancestors) | set(new_ancestors))

    def add_picture_to_group(self, picture, group_):
        """Add a picture to a group and its ancestors.

        :param picture: the picture
        :type picture: Picture
        :param group_: the group
        :type group_: Group
        """
        self.logger.debug(
            "Adding picture %s to group_ %s.", str(picture), str(group_))
        stmt = ('INSERT INTO picture2group (picture, "group") '
                'SELECT $1, $2 WHERE NOT EXISTS '
                '(SELECT 1 FROM picture2group '
                'WHERE picture=$1 AND "group"=$2)')
        for group_key in self._ancestor_keys(group_):
            self.execute_sql(stmt, picture.key, group_key)
            _GROUP_CACHE.remove(group_key)

    def remove_picture_from_group(self, picture, group):
        """Remove a picture from a group, its descendants, and unused parents.

        :param picture: the picture
        :type picture: Picture
        :param group: the group
        :type group: Group
        """
        self.logger.debug(
            "Removing picture %s from series %s.", str(picture), str(group))
        assigned_stmt = 'SELECT "group" FROM picture2group WHERE picture=$1'
        assigned_keys = {row[0] for row in
                         self.conn.prepare(assigned_stmt)(picture.key)}
        group_keys = self._hierarchy_keys_to_remove(
            group.key, self._parent_keys('groups'), assigned_keys)
        stmt = 'DELETE FROM picture2group WHERE picture=$1 AND "group"=$2'
        for group_key in group_keys:
            self.execute_sql(stmt, picture.key, group_key)
            _GROUP_CACHE.remove(group_key)

    def add_tag_to_group(self, group_, tag):
        """Add tag to a group.

        :param group_: the group
        :type group_: Group
        :param tag: the tag
        :type tag: Tag
        """
        self.logger.debug("Adding tag %s to group %s.", str(tag), str(group_))
        stmt = ('INSERT INTO group2tag ("group", tag) '
            'SELECT $1, $2 WHERE NOT EXISTS '
            '(SELECT 1 FROM group2tag WHERE "group"=$1 AND tag=$2)')
        for tag_key in self._ancestor_keys(tag):
            self.execute_sql(stmt, group_.key, tag_key)
        _GROUP_CACHE.remove(group_.key)

    def remove_tag_from_group(self, group_, tag):
        """Remove tag from a group.

        :param group_: the group
        :type group_: Group
        :param tag: the tag
        :type tag: Tag
        """
        self.logger.debug("Removing tag %s from group %s.", str(tag), str(group_))
        assigned_stmt = 'SELECT tag FROM group2tag WHERE "group"=$1'
        assigned_keys = {row[0] for row in
                         self.conn.prepare(assigned_stmt)(group_.key)}
        tag_keys = self._hierarchy_keys_to_remove(
            tag.key, self._parent_keys('tags'), assigned_keys)
        stmt = 'DELETE FROM group2tag WHERE "group"=$1 AND tag=$2'
        for tag_key in tag_keys:
            self.execute_sql(stmt, group_.key, tag_key)
        _GROUP_CACHE.remove(group_.key)

    def set_tags_for_group(self, group_, tags):
        """Set the group's tags to exactly tags plus their ancestors.

        Unlike removing tags one by one with remove_tag_from_group, this
        keeps a selected parent when only its child was deselected.

        :param group_: the group
        :type group_: Group
        :param tags: the selected tags
        :type tags: [Tag]
        """
        keys = self._closure({tag.key for tag in tags},
                             self._parent_keys('tags'))
        self._set_assignments('group2tag', '"group"', 'tag', group_.key, keys)
        _GROUP_CACHE.remove(group_.key)

    def set_groups_for_picture(self, picture, groups):
        """Set the picture's groups to exactly groups plus their ancestors.

        :param picture: the picture
        :type picture: Picture
        :param groups: the selected groups
        :type groups: [Group]
        """
        self.change_groups_for_picture(picture, groups, None)

    def change_groups_for_picture(self, picture, groups_to_add,
                                  groups_to_remove):
        """Add and remove groups of a picture, keeping everything else.

        Removed groups take their subgroups with them. The result is closed
        under ancestors, so an ancestor that is still implied, or still
        assigned, stays. With groups_to_remove None, the picture's groups
        are replaced by groups_to_add instead.

        :param picture: the picture
        :type picture: Picture
        :param groups_to_add: groups to assign
        :type groups_to_add: [Group]
        :param groups_to_remove: groups to unassign, or None to replace
        :type groups_to_remove: [Group] or None
        """
        parent_keys = self._parent_keys('groups')
        add_keys = {group.key for group in groups_to_add}
        if groups_to_remove is None:
            kept_keys = set()
        else:
            assigned_stmt = ('SELECT "group" FROM picture2group '
                             'WHERE picture=$1')
            assigned_keys = {row[0] for row in
                             self.conn.prepare(assigned_stmt)(picture.key)}
            kept_keys = assigned_keys - self._subtree(
                {group.key for group in groups_to_remove}, parent_keys)
        keys = self._closure(kept_keys | add_keys, parent_keys)
        removed = self._set_assignments('picture2group', 'picture', '"group"',
                                        picture.key, keys)
        for group_key in removed | keys:
            _GROUP_CACHE.remove(group_key)

    def retrieve_tags_for_group(self, group_):
        """Retrieve tags assigned to given group.

        :param group_: the group.
        :type group_: Group
        :return: assigned tags
        :rtype: [Tag]
        """
        self.logger.debug("retrieve_tags_for_group(%s)", str(group_))
        stmt = 'SELECT id, identifier, description, parent ' \
               'FROM tags WHERE id IN (SELECT tag ' \
               'FROM group2tag WHERE "group"=$1)'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(group_.key)
        records = [self._create_tag(*row) for row in result]
        return list(records)

    def retrieve_groups_by_tag(self, tag_):
        """Retrieve groups associated with given tag.

        :param tag_: tag
        :type tag_: Tag
        :return: groups.
        :rtype: [Group]
        """
        self.logger.debug("retrieve_groups_by_tag(%s)", str(tag_))
        stmt = 'SELECT id, identifier, description, parent ' \
               'FROM groups WHERE id IN (SELECT "group" ' \
               'FROM group2tag WHERE tag=$1)'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(tag_.key)
        records = [self._create_group(*row) for row in result]
        return list(records)

    def retrieve_group_by_key(self, key):
        """Retrieve series by key.

        :param key: the id of the series
        :type key: int
        :return: group.
        :rtype: Group
        """
        if key in _GROUP_CACHE:
            return _GROUP_CACHE.get(key)
        self.logger.debug("retrieve_group_by_key(%s)", str(key))
        stmt = 'SELECT id, identifier, description, parent  ' \
               'FROM groups WHERE "id"=$1'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(key)
        if not result:
            return None
        row = result[0]
        return self._create_group(*(list(row)))

    def retrieve_groups_by_name(self, name):
        """Retrieve groups by name.

        :param name: the name of the group
        :type name: str
        :return: groups.
        :rtype: [Group]
        """
        self.logger.debug("retrieve_groups_by_name(%s)", name)
        stmt = 'SELECT id, identifier, description, parent ' \
               'FROM groups WHERE "identifier"=$1'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(name)
        records = [self._create_group(*row) for row in result]
        return list(records)

    def _build_group_filter_sql(self, name, tags=None, limit=None,
                                description='%'):
        """Build a de-duplicated group filter query that requires all tags.

        The selected filter tags must all be present on the same group. The
        result should contain one row per matching group record only, with no
        parent/child sibling expansion from the join table.
        """
        tag_keys = [str(tag.key) for tag in tags or []]
        stmt = (
            'SELECT DISTINCT g.id, g.identifier, g.description, g.parent '
            'FROM groups g '
            'WHERE g."identifier" LIKE $1 '
            'AND COALESCE(g.description, \'\') LIKE $2 '
        )
        if tag_keys:
            for tag_key in tag_keys:
                stmt += (
                    'AND EXISTS (SELECT 1 FROM group2tag gt '
                    'WHERE gt."group" = g.id AND gt.tag = {}) '
                ).format(tag_key)
        if limit is not None:
            stmt += ' LIMIT {}'.format(limit)
        return stmt

    def retrieve_groups_by_name_segment(self, name, tags=None, limit=None,
                                        description='%'):
        """Retrieve groups by name segment using wildcards.

        Example: name: 'a%'

        :param name: the name of the series
        :type name: str
        :param tags: tags which groups shall have.
        :type tags: [Tag]
        :param limit: maximum number of records to retrieve.
        :type limit: int
        :return: groups.
        :rtype: [Group]
        """
        self.logger.debug("retrieve_groups_by_name_segment(%s)", name)
        stmt = self._build_group_filter_sql(name, tags or [], limit,
                            description)
        stmt_ = self.conn.prepare(stmt)
        rows = list(stmt_(name, description))
        group_ids = [row[0] for row in rows]
        tags_by_group = self._batch_tags_for_groups(group_ids)
        pictures_by_group = self._batch_pictures_for_groups(group_ids)
        row_by_id = {row[0]: row for row in rows}
        records = [self._create_group_from_rows(row[0], row_by_id,
                                                tags_by_group, pictures_by_group)
                  for row in rows]
        return list(records)

    def retrieve_all_groups(self):
        """Get all groups from database.

        :return: groups.
        :rtype: [Group]
        """
        self.logger.debug("retrieve_all_groups()")
        stmt = 'SELECT id, identifier, description, parent FROM groups'
        stmt_ = self.conn.prepare(stmt)
        rows = list(stmt_())
        group_ids = [row[0] for row in rows]
        tags_by_group = self._batch_tags_for_groups(group_ids)
        pictures_by_group = self._batch_pictures_for_groups(group_ids)
        row_by_id = {row[0]: row for row in rows}
        records = [self._create_group_from_rows(row[0], row_by_id,
                                                tags_by_group, pictures_by_group)
                  for row in rows]
        return list(records)

    def _create_group_from_rows(self, key, row_by_id, tags_by_group,
                                pictures_by_group):
        """Build a group (and its ancestor chain) from already-fetched rows.

        Resolving a parent via retrieve_group_by_key() per group would issue
        one DB round-trip per ancestor when hydrating a whole result set
        (N+1). Since the full batch of rows is already in memory, ancestors
        are built from there instead, falling back to a DB lookup only if a
        parent id is missing from the batch (e.g. a filtered result set).
        """
        try:
            return _GROUP_CACHE.get(key)
        except KeyError:
            pass
        row = row_by_id.get(key)
        if row is None:
            return self.retrieve_group_by_key(key)
        _, identifier, description, parent_id = row
        parent = self._create_group_from_rows(
            parent_id, row_by_id, tags_by_group, pictures_by_group) \
            if parent_id is not None else None
        group = Group(key, identifier, description, parent=parent)
        group.pictures = pictures_by_group[key]
        group.tags = tags_by_group[key]
        _GROUP_CACHE.put(key, group)
        return group

    def retrieve_pictures_for_group(self, group_):
        """Retrieve pictures assigned to given group.

        :param group_: given group.
        :type group_: Group
        :return: pictures assigned to group
        :rtype: [Picture]
        """
        self.logger.debug("retrieve_pictures_for_group(%s)", str(group_))
        stmt = 'SELECT id, identifier, path, description, hash FROM pictures ' \
               'WHERE id IN (SELECT ' \
               'picture FROM picture2group WHERE "group"=$1)'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(group_.key)
        records = [self._create_picture(*row) for row in result]
        return list(records)

    def retrieve_groups_for_picture(self, picture):
        """Retrieve all groups for given picture.

        :param picture: the id of the picture
        :return: groups.
        :rtype: [Group]
        """
        self.logger.debug("retrieve_groups_for_picture(%s)", str(picture))
        stmt = 'SELECT id, identifier, description, parent FROM groups ' \
               'WHERE id IN (SELECT ' \
               '"group" FROM picture2group WHERE picture=$1)'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(picture.key)
        records = [self._create_group(*row) for row in result]
        return list(records)

    def number_of_groups(self):
        """Provide number of groups currently in database."""
        self.logger.debug("number_of_groups()")
        stmt = 'SELECT count(*) FROM groups'
        return self.conn.query.first(stmt)

    def _create_group(self, key, identifier, description, parent_id,
                      pictures=None, tags=None):
        """Create a Group instance from raw database record info.

        Creates parent object if required. If ``pictures``/``tags`` are
        given (e.g. from a batch lookup for a whole result set), they are
        used directly instead of issuing separate per-group queries.
        """
        try:
            return _GROUP_CACHE.get(key)
        except KeyError:
            self.logger.debug(
                "_create_group(%s, %s, ...)", str(key), identifier)
            if parent_id is not None:
                parent = self.retrieve_group_by_key(parent_id)
            else:
                parent = None
            group = Group(key, identifier, description, parent=parent)
            group.pictures = pictures if pictures is not None \
                else self.retrieve_pictures_for_group(group)
            group.tags = tags if tags is not None \
                else self.retrieve_tags_for_group(group)
            _GROUP_CACHE.put(key, group)
            return group

    def _batch_tags_for_groups(self, group_ids):
        """Fetch tags for many groups in a single query, keyed by id.

        Avoids issuing one retrieve_tags_for_group query per group (N+1)
        when hydrating a whole result set of groups.

        :param group_ids: group keys to fetch tags for.
        :type group_ids: [int]
        :return: tags per group id.
        :rtype: dict[int, [Tag]]
        """
        tags_by_group = defaultdict(list)
        uncached_ids = [gid for gid in group_ids if gid not in _GROUP_CACHE]
        if not uncached_ids:
            return tags_by_group
        ids = ','.join(str(int(gid)) for gid in uncached_ids)
        stmt = ('SELECT g2t."group", t.id, t.identifier, t.description, '
               't.parent FROM group2tag g2t JOIN tags t ON t.id = g2t.tag '
               'WHERE g2t."group" IN ({})').format(ids)
        stmt_ = self.conn.prepare(stmt)
        for group_id, tag_id, tag_identifier, tag_description, parent \
                in stmt_():
            tag = self._create_tag(tag_id, tag_identifier, tag_description,
                                   parent)
            tags_by_group[group_id].append(tag)
        return tags_by_group

    def _batch_pictures_for_groups(self, group_ids):
        """Fetch pictures for many groups in a single query, keyed by id.

        Avoids issuing one retrieve_pictures_for_group query per group (N+1),
        which itself would issue one further tag query per picture, when
        hydrating a whole result set of groups.

        :param group_ids: group keys to fetch pictures for.
        :type group_ids: [int]
        :return: pictures per group id.
        :rtype: dict[int, [Picture]]
        """
        pictures_by_group = defaultdict(list)
        uncached_ids = [gid for gid in group_ids if gid not in _GROUP_CACHE]
        if not uncached_ids:
            return pictures_by_group
        ids = ','.join(str(int(gid)) for gid in uncached_ids)
        stmt = ('SELECT p2g."group", p.id, p.identifier, p.path, '
               'p.description, p.hash FROM picture2group p2g '
               'JOIN pictures p ON p.id = p2g.picture '
               'WHERE p2g."group" IN ({})').format(ids)
        stmt_ = self.conn.prepare(stmt)
        rows = list(stmt_())
        tags_by_picture = self._batch_tags_for_pictures(
            [row[1] for row in rows])
        for group_id, pic_id, identifier, path, description, hash_value \
                in rows:
            picture = self._create_picture(
                pic_id, identifier, path, description, hash_value,
                tags=tags_by_picture[pic_id])
            pictures_by_group[group_id].append(picture)
        return pictures_by_group

    # ------ picture related

    def add_picture(self, picture):
        """Add a new picture.

        :param picture: picture to add
        :type picture: Picture
        """
        self.logger.debug("add_picture(%s)", str(picture))
        stmt = "INSERT INTO pictures (identifier, path, description, hash) " \
             "VALUES ($1, $2, $3, $4) RETURNING id"
        try:
            result = self.execute_sql(stmt, picture.name,
                                     picture.path, picture.description,
                                     picture.hash)
            if result:
                picture.key = result[0][0]
        except UniqueError as uq_err:
            raise DuplicateException(picture, uq_err)

    def update_picture(self, picture):
        """Update picture record."""
        self.logger.debug("update_picture(%s)", str(picture))
        stmt = "UPDATE pictures SET identifier=$1, path=$2, " \
             "description=$3, hash=$4 WHERE id=$5"
        self.execute_sql(stmt, picture.name,
                         picture.path,
                         picture.description,
                         picture.hash,
                         picture.key)
        _PICTURE_CACHE.remove(picture.key)

    def delete_picture(self, picture):
        """Delete given picture together with its tag and group
        assignments."""
        self.logger.debug("delete_picture(%s)", str(picture))
        stmt_tags = "DELETE FROM picture2tag WHERE picture=$1"
        stmt_groups = 'DELETE FROM picture2group WHERE picture=$1 ' \
                      'RETURNING "group"'
        stmt_pic = "DELETE FROM pictures WHERE id=$1"
        _, group_rows, _ = self.execute_in_transaction(
            [(stmt_tags, (picture.key,)),
             (stmt_groups, (picture.key,)),
             (stmt_pic, (picture.key,))])
        _PICTURE_CACHE.remove(picture.key)
        # Cached groups hold the deleted picture in their picture list.
        for (group_key,) in group_rows:
            _GROUP_CACHE.remove(group_key)

    def add_tag_to_picture(self, picture, tag):
        """Add a tag and its ancestors to a picture.

        :param picture: the picture
        :type picture: Picture
        :param tag: the tag
        :type tag: Tag
        """
        self.logger.debug(
            "add_tag_to_picture(%s, %s)", repr(picture), repr(tag))
        stmt = ('INSERT INTO picture2tag (picture, tag) '
                'SELECT $1, $2 WHERE NOT EXISTS '
                '(SELECT 1 FROM picture2tag WHERE picture=$1 AND tag=$2)')
        tag_keys = set()
        current_tag = tag
        while current_tag is not None and current_tag.key not in tag_keys:
            tag_keys.add(current_tag.key)
            self.execute_sql(stmt, picture.key, current_tag.key)
            current_tag = current_tag.parent
        _PICTURE_CACHE.remove(picture.key)

    def remove_tag_from_picture(self, picture, tag):
        """Remove a tag, its descendants, and unused ancestors from a picture.

        :param picture: the picture
        :type picture: Picture
        :param tag: the tag
        :type tag: Tag
        """
        self.logger.debug(
            "remove_tag_from_picture(%s, %s)", repr(picture), repr(tag))
        assigned_stmt = 'SELECT tag FROM picture2tag WHERE picture=$1'
        assigned_keys = {row[0] for row in
                         self.conn.prepare(assigned_stmt)(picture.key)}
        tag_keys = self._hierarchy_keys_to_remove(
            tag.key, self._parent_keys('tags'), assigned_keys)
        stmt = 'DELETE FROM picture2tag WHERE picture=$1 AND tag=$2'
        for tag_key in tag_keys:
            self.execute_sql(stmt, picture.key, tag_key)
        _PICTURE_CACHE.remove(picture.key)

    def set_tags_for_picture(self, picture, tags):
        """Set the picture's tags to exactly tags plus their ancestors.

        Unlike removing tags one by one with remove_tag_from_picture, this
        keeps a selected parent when only its child was deselected.

        :param picture: the picture
        :type picture: Picture
        :param tags: the selected tags
        :type tags: [Tag]
        """
        keys = self._closure({tag.key for tag in tags},
                             self._parent_keys('tags'))
        self._set_assignments('picture2tag', 'picture', 'tag', picture.key,
                              keys)
        _PICTURE_CACHE.remove(picture.key)

    def retrieve_picture_by_key(self, key):
        """Retrieve picture by key.

        :param key: the id of the picture
        :type key: int
        :return: picture.
        :rtype: Picture
        """
        if key in _PICTURE_CACHE:
            return _PICTURE_CACHE.get(key)
        self.logger.debug("retrieve_picture_by_key(%s)", repr(key))
        stmt = 'SELECT id, identifier, path, description, hash ' \
               'FROM pictures WHERE "id"=$1'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(key)
        if not result:
            return None
        row = result[0]
        return self._create_picture(*(list(row)))

    def retrieve_picture_by_path(self, path):
        """Retrieve picture by path.

        :param path: the path to the picture
        :type path: str
        :return: picture.
        :rtype: Picture
        """
        self.logger.debug('retrieve_picture_by_path(%s)', path)
        stmt = 'SELECT id, identifier, path, description, hash ' \
               'FROM pictures WHERE "path"=$1'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(path)
        if not result:
            return None
        row = result[0]
        return self._create_picture(*(list(row)))

    def retrieve_all_pictures(self):
        """Retrieve all pictures from the database."""
        self.logger.debug('retrieve_all_pictures()')
        stmt = 'SELECT id, identifier, path, description, hash FROM pictures'
        stmt_ = self.conn.prepare(stmt)
        rows = list(stmt_())
        tags_by_picture = self._batch_tags_for_pictures(
            [row[0] for row in rows])
        records = [self._create_picture(*row, tags=tags_by_picture[row[0]])
                  for row in rows]
        records.sort()
        return list(records)

    def retrieve_all_picture_paths(self):
        """Retrieve the set of paths of all registered pictures."""
        self.logger.debug('retrieve_all_picture_paths()')
        stmt = 'SELECT path FROM pictures'
        stmt_ = self.conn.prepare(stmt)
        return {row[0] for row in stmt_()}

    def retrieve_filtered_pictures(self, path, description, limit, groups,
                                   tags, excluded_groups=None,
                                   excluded_tags=None):
        """Retrieve picture by path and description segments using wildcards.

        Example: Path: '%jpg'
        Example: Description: 'vacation%'

        :param path: the path to the picture
        :type path: str
        :param description: the description to filter on
        :type description: str
        :param limit: maximum number of records to retrieve
        :type limit: int
        :param groups: limit result set based on given list of groups
        :type groups: [Group]
        :param tags: limit result set based on given list of tags
        :type tags: [Tag]
        :param excluded_groups: exclude pictures assigned to these groups.
        :type excluded_groups: [Group]
        :param excluded_tags: exclude pictures assigned to these tags.
        :type excluded_tags: [Tag]
        :return: pictures matching given path, description, groups, and tags.
        :rtype: [Picture]
        """
        self.logger.debug(
            "retrieve_filtered_pictures(%s, %s, %s, ...)", path,
            description, str(limit))
        # Excluding a hierarchical group/tag must exclude its whole subtree,
        # not just pictures assigned to the exact excluded id.
        descendants_group = ('(WITH RECURSIVE descendants(id) AS (' \
                             'SELECT id FROM groups WHERE id = {0} ' \
                             'UNION ALL ' \
                             'SELECT g.id FROM groups g JOIN descendants d ' \
                             'ON g.parent = d.id' \
                             ') SELECT id FROM descendants)')
        descendants_tag = ('(WITH RECURSIVE descendants(id) AS (' \
                           'SELECT id FROM tags WHERE id = {0} ' \
                           'UNION ALL ' \
                           'SELECT t.id FROM tags t JOIN descendants d ' \
                           'ON t.parent = d.id' \
                           ') SELECT id FROM descendants)')
        stmt_p = 'SELECT DISTINCT id, identifier, path, description, hash ' \
                 'FROM pictures WHERE ' \
                 '"path" LIKE $1 AND COALESCE("description", \'\') LIKE $2'
        for item in excluded_groups or []:
            stmt_p += ' AND NOT EXISTS (SELECT 1 FROM picture2group p2g '
            stmt_p += 'WHERE p2g.picture = pictures.id AND p2g."group" IN {})'.format(
                descendants_group.format(str(item.key)))
        for item in excluded_tags or []:
            stmt_p += ' AND NOT EXISTS (SELECT 1 FROM picture2tag p2t '
            stmt_p += 'WHERE p2t.picture = pictures.id AND p2t.tag IN {})'.format(
                descendants_tag.format(str(item.key)))
        stmt_s = 'SELECT DISTINCT id, identifier, path, description, hash ' \
                 'FROM pictures, picture2group WHERE ' \
                 'pictures.id=picture2group.picture AND ' \
                 'picture2group.group={}'
        stmt_t = 'SELECT DISTINCT id, identifier, path, description, hash ' \
                 'FROM pictures, picture2tag WHERE ' \
                 'pictures.id=picture2tag.picture AND picture2tag.tag={}'
        stmt = stmt_p
        for item in groups:
            stmt += ' INTERSECT ' + stmt_s.format(str(item.key))
        for item in tags:
            stmt += ' INTERSECT ' + stmt_t.format(str(item.key))
        stmt = 'SELECT * FROM ({}) AS filtered_pictures ORDER BY path'.format(
            stmt)
        if limit is not None:
            stmt += ' LIMIT {}'.format(limit)
        self.logger.debug(stmt)
        stmt_ = self.conn.prepare(stmt)
        rows = list(stmt_(path, description))
        tags_by_picture = self._batch_tags_for_pictures(
            [row[0] for row in rows])
        records = [self._create_picture(*row, tags=tags_by_picture[row[0]])
                  for row in rows]
        records.sort()
        return list(records)

    def retrieve_tags_for_picture(self, picture):
        """Retrieve all tags for given picture.

        :param picture: the picture to get the tags for
        :type picture: Picture
        :return: tags.
        :rtype: [Tag]
        """
        self.logger.debug("retrieve_tags_for_picture(%s)", repr(picture))
        stmt = 'SELECT id, identifier, description, parent ' \
               'FROM tags WHERE id IN (SELECT tag ' \
               'FROM picture2tag WHERE picture=$1)'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(picture.key)
        records = [self._create_tag(*row) for row in result]
        return list(records)

    def retrieve_pictures_by_tag(self, tag_):
        """Retrieve pictures which have tag assigned.

        :param tag_: pictures shall have assigned this tag
        :type tag_: Tag
        :return: pictures with tag
        :rtype: [Picture]
        """
        self.logger.debug("retrieve_pictures_by_tag(%s)", repr(tag_))
        stmt = 'SELECT id, identifier, path, description, hash FROM pictures ' \
               'WHERE id IN (SELECT ' \
               'picture FROM picture2tag WHERE tag=$1)'
        stmt_ = self.conn.prepare(stmt)
        rows = list(stmt_(tag_.key))
        tags_by_picture = self._batch_tags_for_pictures(
            [row[0] for row in rows])
        records = [self._create_picture(*row, tags=tags_by_picture[row[0]])
                  for row in rows]
        return list(records)

    def retrieve_pictures_without_tags(self, limit=None):
        """Retrieve pictures that have no tag assignments at all.

        :param limit: maximum number of records to retrieve
        :type limit: int or None
        :return: pictures without tags.
        :rtype: [Picture]

        Express the search as a database anti-join (`NOT EXISTS`) and avoid
        the per-picture tag hydration path because untagged pictures cannot
        have any tag objects to materialize.
        """
        self.logger.debug("retrieve_pictures_without_tags()")
        stmt = 'SELECT p.id, p.identifier, p.path, p.description, p.hash ' \
               'FROM pictures p WHERE NOT EXISTS ' \
               '(SELECT 1 FROM picture2tag p2t WHERE p2t.picture = p.id) ' \
               'ORDER BY p.path'
        if limit is not None:
            stmt += ' LIMIT ' + str(limit)
        stmt_ = self.conn.prepare(stmt)
        result = stmt_()
        records = [self._create_picture(*row, load_tags=False)
                   for row in result]
        return list(records)

    def retrieve_duplicate_pictures(self):
        """Retrieve all pictures whose hash occurs more than once."""
        self.logger.debug("retrieve_duplicate_pictures()")
        stmt = 'SELECT id, identifier, path, description, hash FROM pictures ' \
               'WHERE hash IS NOT NULL AND hash IN (' \
               'SELECT hash FROM pictures WHERE hash IS NOT NULL ' \
               'GROUP BY hash HAVING count(*) > 1) ORDER BY hash'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_()
        records = [self._create_picture(*row) for row in result]
        return list(records)

    def number_of_pictures(self):
        """Provide number of pictures currently in database."""
        self.logger.debug('number_of_pictures()')
        stmt = 'SELECT count(*) FROM pictures'
        return self.conn.query.first(stmt)

    def _create_picture(self, key, identifier, path, description,
                        hash_value, load_tags=True, tags=None):
        """Create a Picture instance from raw database record info.

        Creates parent object if required. If ``tags`` is given (e.g. from a
        batch lookup for a whole result set), it is used directly instead of
        issuing a separate per-picture query. The caller may otherwise opt
        out of the follow-up tag hydration query when the retrieval path is
        known to produce tag-free pictures such as the untagged image search.
        """
        try:
            return _PICTURE_CACHE.get(key)
        except KeyError:
            self.logger.debug(
                "_create_picture(%s, %s, ...)", str(key), identifier)
            picture = Picture(key, identifier, path, description, hash_value)
            if tags is not None:
                picture.tags = tags
            elif load_tags:
                picture.tags = self.retrieve_tags_for_picture(picture)
            else:
                picture.tags = []
            _PICTURE_CACHE.put(key, picture)
            return picture

    def _batch_tags_for_pictures(self, picture_ids):
        """Fetch tags for many pictures in a single query, keyed by id.

        Avoids issuing one retrieve_tags_for_picture query per picture (N+1)
        when hydrating a whole result set of pictures.

        :param picture_ids: picture keys to fetch tags for.
        :type picture_ids: [int]
        :return: tags per picture id.
        :rtype: dict[int, [Tag]]
        """
        tags_by_picture = defaultdict(list)
        uncached_ids = [pid for pid in picture_ids if pid not in _PICTURE_CACHE]
        if not uncached_ids:
            return tags_by_picture
        ids = ','.join(str(int(pid)) for pid in uncached_ids)
        stmt = ('SELECT p2t.picture, t.id, t.identifier, t.description, '
               't.parent FROM picture2tag p2t JOIN tags t ON t.id = p2t.tag '
               'WHERE p2t.picture IN ({})').format(ids)
        stmt_ = self.conn.prepare(stmt)
        for picture_id, tag_id, tag_identifier, tag_description, parent \
                in stmt_():
            tag = self._create_tag(tag_id, tag_identifier, tag_description,
                                   parent)
            tags_by_picture[picture_id].append(tag)
        return tags_by_picture

    # ------ tag related

    def add_tag(self, tag):
        """Add a new tag.

        :param tag: tag to add
        :type tag: Tag
        """
        self.logger.debug("add_tag(%s)", repr(tag))
        stmt = "INSERT INTO tags(identifier, description, parent) VALUES (" \
               "$1, $2, $3) RETURNING id"
        parent = tag.parent.key if tag.parent is not None else None
        try:
            result = self.execute_sql(stmt, tag.name, tag.description, parent)
            if result:
                tag.key = result[0][0]
        except UniqueError as uq_err:
            raise DuplicateException(tag, uq_err)

    def update_tag(self, tag):
        """Update tag record."""
        self.logger.debug("update_tag(%s)", repr(tag))
        stmt = "UPDATE tags SET identifier=$1, description=$2, parent=$3 " \
               "WHERE id=$4"
        parent = tag.parent.key if tag.parent is not None else None
        pic_stmts, picture_keys, _ = self._reparent_assignments(
            tag.key, parent, 'tags', 'picture2tag', 'picture', 'tag')
        grp_stmts, group_keys, _ = self._reparent_assignments(
            tag.key, parent, 'tags', 'group2tag', '"group"', 'tag')
        try:
            self.execute_in_transaction(
                [(stmt, (tag.name, tag.description, parent, tag.key))]
                + pic_stmts + grp_stmts)
        except UniqueError as uq_err:
            raise DuplicateException(tag, uq_err)
        _TAG_CACHE.remove(tag.key)
        for picture_key in picture_keys:
            _PICTURE_CACHE.remove(picture_key)
        for group_key in group_keys:
            _GROUP_CACHE.remove(group_key)

    def delete_tag(self, tag_):
        """Delete given tag and all its assignments."""
        self.logger.debug("delete_tag(%s)", repr(tag_))
        stmt = "DELETE FROM tags WHERE id=$1"
        self.execute_sql(stmt, tag_.key)
        _TAG_CACHE.remove(tag_.key)

    def number_of_tags(self):
        """Provide number of tags currently in database."""
        self.logger.debug("number_of_tags()")
        stmt = 'SELECT count(*) FROM tags'
        return self.conn.query.first(stmt)

    def retrieve_all_tags(self):
        """Get all tags from database.

        :return: tags.
        :rtype: [Tag]
        """
        self.logger.debug("retrieve_all_tags()")
        stmt = 'SELECT id, identifier, description, parent FROM tags'
        stmt_ = self.conn.prepare(stmt)
        records = [self._create_tag(*row) for row in stmt_()]
        return list(records)

    def retrieve_tag_by_name(self, name):
        """Retrieve tag by name.

        :param name: the name of the tag to retrieve
        :type name: str
        :return: tag or None if name is unknown.
        :rtype: Tag
        """
        self.logger.debug("retrieve_tag_by_name(%s)", name)
        stmt = 'SELECT id, identifier, description, parent ' \
               'FROM tags WHERE "identifier"=$1'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(name)
        if not result:
            return None
        return self._create_tag(*(list(result[0])))

    def retrieve_tags_by_name_segment(self, name, description='%'):
        """Retrieve tags by name and description segments using wildcards.

        Example: name: 'a%'

        :param name: the name of the tag
        :type name: str
        :return: tags.
        :rtype: [Tag]
        """
        self.logger.debug("retrieve_tags_by_name_segment(%s)", name)
        stmt = 'SELECT id, identifier, description, parent ' \
             'FROM tags WHERE "identifier" LIKE $1 ' \
             'AND COALESCE(description, \'\') LIKE $2'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(name, description)
        records = [self._create_tag(*row) for row in result]
        return list(records)

    def retrieve_tag_by_key(self, key):
        """Retrieve tag by key.

        :param key: the id of the tag
        :type key: int
        :return: tag.
        :rtype: Tag
        """
        if key in _TAG_CACHE:
            return _TAG_CACHE.get(key)
        self.logger.debug("retrieve_tag_by_key(%s)", str(key))
        stmt = 'SELECT id, identifier, description, parent FROM tags WHERE ' \
               '"id"=$1'
        stmt_ = self.conn.prepare(stmt)
        result = stmt_(key)
        if not result:
            return None
        row = result[0]
        return self._create_tag(*(list(row)))

    def _create_tag(self, key, identifier, description, parent_id):
        """Create a Tag instance from raw database record info.

        Creates parent object if required.
        """
        try:
            return _TAG_CACHE.get(key)
        except KeyError:
            self.logger.debug(
                "_create_tag(%s, %s), ...", str(key), identifier)
            if parent_id is not None:
                parent = self.retrieve_tag_by_key(parent_id)
            else:
                parent = None
            tag = Tag(key, identifier, description, parent=parent)
            _TAG_CACHE.put(key, tag)
            return tag
