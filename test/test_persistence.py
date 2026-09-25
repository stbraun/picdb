# coding=utf-8
"""Tests for persistence."""
# Copyright (c) 2016 Stefan Braun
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

import datetime
import subprocess
from pathlib import Path

from picdb.persistence import create_db, DBParameters, get_db
from picdb.tag import Tag
from picdb.picture import Picture
from picdb.group import Group
from picdb.groupservices import save_group
from picdb.pictureservices import save_picture


# Prefixes for test data
P_TAG = 'UT_T_'
P_PIC = 'UT_P_'
P_GRP = 'UT_G_'

create_db(DBParameters('npix', 'sb', 'sb', '5432'))


class TestPersistence(object):
    """Test case for persistence."""

    def teardown_method(self, method):
        """Clean generated database fixtures after each test method."""
        repo_root = Path(__file__).resolve().parents[1]
        cleanup_script = repo_root / 'test' / 'cleardb.sql'
        subprocess.run(
            ['psql', '-U', 'sb', '-d', 'npix', '-p', '5432', '-f',
             str(cleanup_script)],
            cwd=str(repo_root),
            check=False,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )

    def test_add_and_retrieve_by_name_tag(self):
        tag1 = self._new_tag_t()
        assert tag1 is not None

        get_db().add_tag(tag1)
        tag2 = get_db().retrieve_tag_by_name(tag1.name)

        assert tag2 is not None
        assert tag2.key is not None
        assert tag1.name == tag2.name
        assert tag1.parent == tag2.parent

    def test_update_and_retrieve_by_key_tag(self):
        tag1 = self._new_tag_p()
        tag1.description = 'new description'
        get_db().update_tag(tag1)
        tag2 = get_db().retrieve_tag_by_key(tag1.key)
        assert tag1.description == tag2.description

    def test_add_and_retrieve_picture(self):
        pic1 = self._new_pic_t()
        assert pic1 is not None

        get_db().add_picture(pic1)
        pic2 = get_db().retrieve_picture_by_path(pic1.path)

        assert pic2 is not None
        assert pic2.key is not None
        assert pic1.path == pic2.path

    def test_update_and_retrieve_by_key_picture(self):
        pic1 = self._new_pic_p()
        pic1.description = 'new text'

        get_db().update_picture(pic1)
        pic2 = get_db().retrieve_picture_by_key(pic1.key)

        assert pic2 is not None
        assert pic1.key == pic2.key
        assert pic1.path == pic2.path

    def test_add_tag_to_picture(self):
        picture = self._new_pic_p()
        root_tag = self._new_tag_p()
        parent_tag = self._new_tag_t(parent=root_tag)
        get_db().add_tag(parent_tag)
        child_tag = self._new_tag_t(parent=parent_tag)
        get_db().add_tag(child_tag)

        picture.tags = [child_tag]
        save_picture(picture)
        save_picture(picture)

        tags = get_db().retrieve_tags_for_picture(picture)
        assert {tag.key for tag in tags} == {
            root_tag.key, parent_tag.key, child_tag.key}

    def test_remove_tag_from_picture_keeps_shared_ancestor(self):
        picture = self._new_pic_p()
        root_tag = self._new_tag_p()
        first_child = self._new_tag_t(parent=root_tag)
        get_db().add_tag(first_child)
        second_child = self._new_tag_t(parent=root_tag)
        get_db().add_tag(second_child)
        get_db().add_tag_to_picture(picture, first_child)
        get_db().add_tag_to_picture(picture, second_child)

        get_db().remove_tag_from_picture(picture, first_child)

        tags = get_db().retrieve_tags_for_picture(picture)
        assert {tag.key for tag in tags} == {root_tag.key, second_child.key}

    def test_add_and_retrieve_group(self):
        group1 = self._new_grp_t()
        assert group1 is not None
        get_db().add_group(group1)
        groups = get_db().retrieve_groups_by_name(group1.name)
        assert groups is not None
        assert len(groups) > 0
        group2 = groups[0]
        assert group2.key is not None
        assert group1.name == group2.name
        assert group1.parent == group2.parent

    def test_update_group(self):
        group1 = self._new_grp_p()
        group1.description = 'new text'
        get_db().update_group(group1)
        group2 = get_db().retrieve_group_by_key(group1.key)
        assert group1.description == group2.description

    def test_add_picture_to_group_adds_ancestor_chain(self):
        picture = self._new_pic_p()
        root_group = self._new_grp_p()
        parent_group = self._new_grp_t(parent=root_group)
        get_db().add_group(parent_group)
        child_group = self._new_grp_t(parent=parent_group)
        get_db().add_group(child_group)

        get_db().add_picture_to_group(picture, child_group)

        groups = get_db().retrieve_groups_for_picture(picture)
        assert {group.key for group in groups} == {
            root_group.key, parent_group.key, child_group.key}

    def test_remove_picture_from_group_removes_descendants_and_unused_ancestors(self):
        picture = self._new_pic_p()
        root_group = self._new_grp_p()
        parent_group = self._new_grp_t(parent=root_group)
        get_db().add_group(parent_group)
        child_group = self._new_grp_t(parent=parent_group)
        get_db().add_group(child_group)

        get_db().add_picture_to_group(picture, child_group)
        get_db().remove_picture_from_group(picture, parent_group)

        assert get_db().retrieve_groups_for_picture(picture) == []

    def test_remove_picture_from_group_keeps_shared_ancestor(self):
        picture = self._new_pic_p()
        root_group = self._new_grp_p()
        first_child = self._new_grp_t(parent=root_group)
        get_db().add_group(first_child)
        second_child = self._new_grp_t(parent=root_group)
        get_db().add_group(second_child)
        get_db().add_picture_to_group(picture, first_child)
        get_db().add_picture_to_group(picture, second_child)

        get_db().remove_picture_from_group(picture, first_child)

        groups = get_db().retrieve_groups_for_picture(picture)
        assert {group.key for group in groups} == {
            root_group.key, second_child.key}

    def test_add_tag_to_group(self):
        group1 = self._new_grp_p()
        root_tag = self._new_tag_p()
        parent_tag = self._new_tag_t(parent=root_tag)
        get_db().add_tag(parent_tag)
        child_tag = self._new_tag_t(parent=parent_tag)
        get_db().add_tag(child_tag)

        get_db().add_tag_to_group(group1, child_tag)

        tags = get_db().retrieve_tags_for_group(group1)
        assert {tag.key for tag in tags} == {
            root_tag.key, parent_tag.key, child_tag.key}

        get_db().remove_tag_from_group(group1, parent_tag)

        assert get_db().retrieve_tags_for_group(group1) == []

    def test_add_tag_to_picture_invalidates_picture_cache(self):
        picture = self._new_pic_p()
        tag = self._new_tag_p()
        # Prime the cache with the picture before it has any tags.
        get_db().retrieve_picture_by_key(picture.key)

        get_db().add_tag_to_picture(picture, tag)

        cached = get_db().retrieve_picture_by_key(picture.key)
        assert tag.key in {t.key for t in cached.tags}

    def test_remove_tag_from_picture_invalidates_picture_cache(self):
        picture = self._new_pic_p()
        tag = self._new_tag_p()
        get_db().add_tag_to_picture(picture, tag)
        # Prime the cache with the picture while it still has the tag.
        get_db().retrieve_picture_by_key(picture.key)

        get_db().remove_tag_from_picture(picture, tag)

        cached = get_db().retrieve_picture_by_key(picture.key)
        assert tag.key not in {t.key for t in cached.tags}

    def test_add_picture_to_group_invalidates_group_cache(self):
        group = self._new_grp_p()
        picture = self._new_pic_p()
        # Prime the cache with the group before the picture is assigned.
        get_db().retrieve_group_by_key(group.key)

        get_db().add_picture_to_group(picture, group)

        cached = get_db().retrieve_group_by_key(group.key)
        assert picture.key in {p.key for p in cached.pictures}

    def test_remove_picture_from_group_invalidates_group_cache(self):
        group = self._new_grp_p()
        picture = self._new_pic_p()
        get_db().add_picture_to_group(picture, group)
        # Prime the cache with the group while the picture is still assigned.
        get_db().retrieve_group_by_key(group.key)

        get_db().remove_picture_from_group(picture, group)

        cached = get_db().retrieve_group_by_key(group.key)
        assert picture.key not in {p.key for p in cached.pictures}

    def test_add_tag_to_group_invalidates_group_cache(self):
        group = self._new_grp_p()
        tag = self._new_tag_p()
        get_db().retrieve_group_by_key(group.key)

        get_db().add_tag_to_group(group, tag)

        cached = get_db().retrieve_group_by_key(group.key)
        assert tag.key in {t.key for t in cached.tags}

    def test_remove_tag_from_group_invalidates_group_cache(self):
        group = self._new_grp_p()
        tag = self._new_tag_p()
        get_db().add_tag_to_group(group, tag)
        get_db().retrieve_group_by_key(group.key)

        get_db().remove_tag_from_group(group, tag)

        cached = get_db().retrieve_group_by_key(group.key)
        assert tag.key not in {t.key for t in cached.tags}

    def test_group_save_preserves_tag_ancestor_chain(self):
        group1 = self._new_grp_p()
        root_tag = self._new_tag_p()
        child_tag = self._new_tag_t(parent=root_tag)
        get_db().add_tag(child_tag)
        group1.tags = [child_tag]

        save_group(group1)
        save_group(group1)

        tags = get_db().retrieve_tags_for_group(group1)
        assert {tag.key for tag in tags} == {root_tag.key, child_tag.key}

    def test_retrieve_groups_by_tag(self):
        group1 = self._new_grp_p()
        group2 = self._new_grp_p()
        tag1 = self._new_tag_p()
        get_db().add_tag_to_group(group1, tag1)
        groups = get_db().retrieve_groups_by_tag(tag1)
        assert group1.key in [group.key for group in groups]
        assert group2.key not in [group.key for group in groups]

    def test_add_and_retrieve_pictures_for_group(self):
        pass

    def test_retrieve_pictures_without_tags(self):
        """Pictures lacking any tag assignment should be retrievable."""
        pic_with_tag = self._new_pic_p()
        pic_without_tag = self._new_pic_p()
        tag = self._new_tag_p()

        get_db().add_tag_to_picture(pic_with_tag, tag)

        pictures = get_db().retrieve_pictures_without_tags()
        picture_keys = [picture.key for picture in pictures]

        assert pic_with_tag.key not in picture_keys
        assert pic_without_tag.key in picture_keys

    def _uq_name(self, prefix):
        """Create a unique name with given prefix."""
        dt = datetime.datetime.now()
        return '{}{}{:06d}'.format(prefix, dt.ctime(), dt.microsecond)

    def _new_tag_t(self, description='', parent=None):
        """Create new transient tag."""
        return Tag(None, self._uq_name(P_TAG), description, parent)

    def _new_pic_t(self, description=''):
        """Create new transient picture."""
        name = self._uq_name(P_PIC)
        path = '/path/' + name
        return Picture(None, name, path, description)

    def _new_grp_t(self, description='', parent=None):
        """Create new transient group."""
        return Group(None, self._uq_name(P_GRP), description, parent=parent)

    def _new_tag_p(self, description='', parent=None):
        """Create new persistent tag."""
        tag = self._new_tag_t()
        get_db().add_tag(tag)
        return get_db().retrieve_tag_by_name(tag.name)

    def _new_pic_p(self, description=''):
        """Create new persistent picture."""
        pic = self._new_pic_t()
        get_db().add_picture(pic)
        return get_db().retrieve_picture_by_path(pic.path)

    def _new_grp_p(self, description='', parent=None):
        """Create new persistent group."""
        grp = self._new_grp_t(description, parent)
        get_db().add_group(grp)
        groups = get_db().retrieve_groups_by_name(grp.name)
        assert groups is not None
        assert len(groups) > 0
        return groups[0]
