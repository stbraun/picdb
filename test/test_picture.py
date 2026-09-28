# coding=utf-8
"""Test Picture class."""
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

import os
import tkinter as tk
from collections.abc import Iterable

import picdb.uipictures as uipictures_module
from picdb.app import Application
from picdb.tag import Tag
from picdb.group import Group
from picdb.picture import Picture
from picdb.pictureservices import hash_picture, retrieve_missing_pictures
from picdb.uipictures import common_picture_groups, common_picture_tags, \
    PictureReferenceTree


class TestPicture(object):
    """Test Picture class."""

    def test_hash_picture(self, tmpdir):
        """Hashing a picture reads its file contents."""
        picture_path = tmpdir.join('picture.jpg')
        picture_path.write_binary(b'picture contents')

        assert hash_picture(str(picture_path)) == \
            '48551902ce9f7df17880c3ed98a8e6ab3f91675aa0c8c079ba62c68fd5a219a7'

    def test_scan_folder_for_new_media_sorts_across_directories_before_limit(
            self, monkeypatch):
        """Limit must select the earliest paths by full path, not walk order."""
        def fake_walk(_folder):
            yield ('/root/z_dir', [], ['b.jpg'])
            yield ('/root/a_dir', [], ['a.jpg'])

        monkeypatch.setattr(uipictures_module.os, 'walk', fake_walk)

        result = uipictures_module.PictureManagement._scan_folder_for_new_media(
            '/root', True, set(), 1)

        assert result == [os.path.join('/root/a_dir', 'a.jpg')]

    def test_find_new_pictures_skips_unreadable_files(self, monkeypatch):
        """An unreadable file must not abort the import of the others."""
        management = object.__new__(uipictures_module.PictureManagement)
        management._last_find_new_pictures_folder = None
        management.logger = uipictures_module.logging.getLogger('test')
        added = []
        management.filter_tree = type('FilterTree', (), {
            'limit_var': type('Var', (), {'get': lambda self: 10})(),
            'add_item_to_tree': lambda self, pic: added.append(pic.path),
        })()

        def fake_hash(path):
            if path == '/pics/locked.jpg':
                raise PermissionError('denied')
            return 'hash-' + path

        messages = []
        monkeypatch.setattr(uipictures_module.filedialog, 'askdirectory',
                            lambda **_kw: '/pics')
        monkeypatch.setattr(uipictures_module.messagebox, 'askyesno',
                            lambda **_kw: False)
        monkeypatch.setattr(uipictures_module.messagebox, 'showinfo',
                            lambda **kw: messages.append(kw['message']))
        monkeypatch.setattr(uipictures_module, 'retrieve_all_picture_paths',
                            set)
        monkeypatch.setattr(
            uipictures_module.PictureManagement, '_scan_folder_for_new_media',
            staticmethod(lambda *_a: ['/pics/a.jpg', '/pics/locked.jpg',
                                      '/pics/z.jpg']))
        monkeypatch.setattr(uipictures_module, 'hash_picture', fake_hash)
        monkeypatch.setattr(uipictures_module, 'save_picture',
                            lambda pic: None)

        management.find_new_pictures()

        assert added == ['/pics/a.jpg', '/pics/z.jpg']
        assert '1 unreadable files skipped' in messages[0]

    def test_editor_round_trip_keeps_description_unchanged(self):
        """Reading the editor must not append Tk's trailing newline."""
        root = tk.Tk()
        root.withdraw()
        try:
            editor = uipictures_module.PictureReferenceEditor(root)
            for description in ('Sunset', 'line 1\nline 2', ''):
                picture = Picture(1, 'pic1', '/tmp/pic1.jpg', description)
                for _ in range(3):
                    editor.picture = picture
                    picture = editor.picture
                assert picture.description == description
        finally:
            root.destroy()

    @staticmethod
    def _filtered_view(root, shown):
        """Build a PictureFilteredTreeView with a fake tree backed by shown."""
        view = object.__new__(uipictures_module.PictureFilteredTreeView)
        view.path_filter_var = tk.StringVar(root)
        view.description_filter_var = tk.StringVar(root)
        view.limit_var = tk.IntVar(root)
        view.limit_default = 500
        view.tag_selector = type('Selector', (), {
            'load_items': lambda self, *_a, **_kw: None
        })()
        view.group_selector = type('Selector', (), {
            'load_items': lambda self, *_a, **_kw: None
        })()
        view.tree = type('Tree', (), {
            'clear': lambda self: shown.clear(),
            'add_item': lambda self, item, sort=True: shown.append(item)
        })()
        return view

    def test_clear_selection_empties_the_picture_list(self, monkeypatch):
        """Resetting selection must leave the list empty, not reload it."""
        root = tk.Tk()
        root.withdraw()
        try:
            shown = [Picture(1, 'pic1', '/tmp/pic1.jpg', '')]
            view = self._filtered_view(root, shown)
            view.path_filter_var.set('/tmp/other%')

            def unexpected_retrieve():
                raise AssertionError('reset must not query pictures')

            monkeypatch.setattr(view, '_retrieve_items', unexpected_retrieve)

            view.clear_selection()

            assert shown == []
            assert view.path_filter_var.get() == '%'
            assert view.limit_var.get() == 500
        finally:
            root.destroy()

    def test_load_items_replaces_current_list(self, monkeypatch):
        """Loading with changed criteria replaces the pictures shown."""
        root = tk.Tk()
        root.withdraw()
        try:
            old = Picture(1, 'old', '/tmp/old.jpg', '')
            new = Picture(2, 'new', '/tmp/new.jpg', '')
            shown = [old]
            view = self._filtered_view(root, shown)
            monkeypatch.setattr(view, '_retrieve_items', lambda: [new])

            view.load_items()

            assert shown == [new]
        finally:
            root.destroy()

    def setUp(self):
        """Setup test data."""
        pic1 = Picture(1, 'pic1', '/com/stbraun/pic1.jpg', 'Picture 1')
        pic2 = Picture(2, 'pic2', '/com/stbraun/pic2.jpg', 'Picture 2')
        tag1 = Tag(1, 'tag1', 'Tag 1', None)
        tag2 = Tag(2, 'tag2', 'Tag 2', None)

    def test_untagged_picture_is_truthy(self):
        """Truthiness must not depend on the number of assigned tags."""
        assert Picture(1, 'pic1', '/com/stbraun/pic1.jpg')
        assert Group(1, 'empty', '')

    def test_compare_with_none(self):
        """Comparing a picture with None or another type must not crash."""
        pic1 = Picture(1, 'pic1', '/com/stbraun/pic1.jpg', 'Picture 1')
        assert (pic1 == None) is False
        assert pic1 != 'pic1'

    def test_is_iterable(self):
        """Instances of Picture shall be iterable."""
        pic1 = Picture(1, 'pic1', '/com/stbraun/pic1.jpg', 'Picture 1')
        assert isinstance(pic1, Iterable)

    def test_assign_tag(self):
        """Test assigning a tag."""
        pic1 = Picture(1, 'pic1', '/com/stbraun/pic1.jpg', 'Picture 1')
        tag1 = Tag(1, 'tag1', 'Tag 1', None)
        tag2 = Tag(2, 'tag2', 'Tag 2', None)
        assert 0 == len(pic1), 'No tags assigned.'
        pic1.assign_tag(tag1)
        assert 1 == len(pic1), 'One tags assigned.'
        assert tag1 in pic1
        pic1.assign_tag(tag2)
        assert 2 == len(pic1), 'Two tags assigned.'
        assert tag2 in pic1

    def test_assign_same_tag_multiple_times(self):
        """Test assigning same tag multiple times."""
        pic1 = Picture(1, 'pic1', '/com/stbraun/pic1.jpg', 'Picture 1')
        tag1 = Tag(1, 'tag1', 'Tag 1', None)
        pic1.assign_tag(tag1)
        assert 1 == len(pic1), 'One tags assigned.'
        # assign same tag again.
        pic1.assign_tag(tag1)
        assert 1 == len(pic1), 'One tags assigned.'

    def test_remove_tag(self):
        """Remove tag from picture."""
        pic1 = Picture(1, 'pic1', '/com/stbraun/pic1.jpg', 'Picture 1')
        tag1 = Tag(1, 'tag1', 'Tag 1', None)
        tag2 = Tag(2, 'tag2', 'Tag 2', None)
        pic1.assign_tag(tag1)
        pic1.assign_tag(tag2)
        assert 2 == len(pic1), 'Two tags assigned.'
        assert tag1 in pic1
        assert tag2 in pic1
        pic1.remove_tag(tag1)
        assert 1 == len(pic1), 'One tags left.'
        assert tag1 not in pic1
        assert tag2 in pic1

    def test_contains(self):
        """Check if tag is assigned to picture."""
        pic1 = Picture(1, 'pic1', '/com/stbraun/pic1.jpg', 'Picture 1')
        tag1 = Tag(1, 'tag1', 'Tag 1', None)
        tag2 = Tag(2, 'tag2', 'Tag 2', None)
        pic1.assign_tag(tag1)
        assert tag1 in pic1
        assert tag2 not in pic1

    def test_common_picture_tags(self):
        """Common tags should be returned for all selected pictures."""
        pic1 = Picture(1, 'pic1', '/com/stbraun/pic1.jpg', 'Picture 1')
        pic2 = Picture(2, 'pic2', '/com/stbraun/pic2.jpg', 'Picture 2')
        tag1 = Tag(1, 'tag1', 'Tag 1', None)
        tag2 = Tag(2, 'tag2', 'Tag 2', None)
        tag3 = Tag(3, 'tag3', 'Tag 3', None)
        pic1.tags = [tag1, tag2]
        pic2.tags = [tag1, tag3]
        assert [tag1] == common_picture_tags([pic1, pic2])

    def test_common_picture_tags_empty(self):
        """No common tags are returned when the picture set is empty."""
        assert [] == common_picture_tags([])

    def test_common_picture_groups_uses_ids(self, monkeypatch):
        """Common groups are intersected by key, not identifier."""
        pic1 = Picture(1, 'pic1', '/com/stbraun/pic1.jpg')
        pic2 = Picture(2, 'pic2', '/com/stbraun/pic2.jpg')
        shared = Group(10, 'same', 'Shared')
        same_name_different_group = Group(11, 'same', 'Other')

        assignments = {
            pic1.key: [shared],
            pic2.key: [same_name_different_group],
        }
        monkeypatch.setattr(uipictures_module,
                            'retrieve_groups_for_picture',
                            lambda picture: assignments[picture.key])

        assert [] == common_picture_groups([pic1, pic2])

    def test_retrieve_missing_pictures(self, tmp_path):
        """Pictures whose files disappeared from disk are reported."""
        existing_path = tmp_path / 'existing.jpg'
        existing_path.write_bytes(b'img')
        missing_path = tmp_path / 'missing.jpg'
        pic1 = Picture(1, 'pic1', str(existing_path), 'Picture 1')
        pic2 = Picture(2, 'pic2', str(missing_path), 'Picture 2')

        assert [pic2] == retrieve_missing_pictures([pic1, pic2])

    def test_delete_items_without_groups_deletes_picture(self, monkeypatch):
        """Deleting from the tree delegates to delete_picture."""
        deleted = []

        def fake_delete_picture(picture, delete_file=False):
            deleted.append((picture, delete_file))

        monkeypatch.setattr(uipictures_module, 'delete_picture',
                            fake_delete_picture)

        tree = PictureReferenceTree.__new__(PictureReferenceTree)
        picture = Picture(7, 'pic7', '/tmp/pic7.jpg', 'desc')

        tree._delete_items([picture])

        assert [(picture, False)] == deleted

    def test_delete_items_can_request_file_delete(self, monkeypatch):
        """Picture-tree deletion can request an optional filesystem delete."""
        deleted = []

        def fake_delete_picture(picture, delete_file=False):
            deleted.append((picture, delete_file))

        monkeypatch.setattr(uipictures_module, 'delete_picture',
                            fake_delete_picture)

        tree = PictureReferenceTree.__new__(PictureReferenceTree)
        picture = Picture(7, 'pic7', '/tmp/pic7.jpg', 'desc')

        tree._delete_items([picture], delete_file=True)

        assert [(picture, True)] == deleted

    def test_recalculate_selected_pic_hash(self, tmp_path, monkeypatch):
        """Recalculating hash updates picture hash and calls save_picture."""
        img_file = tmp_path / 'test_img.jpg'
        img_file.write_bytes(b'new file content')

        saved = []

        def fake_save_picture(pic):
            saved.append(pic)

        monkeypatch.setattr(uipictures_module, 'save_picture', fake_save_picture)

        picture = Picture(1, 'pic1', str(img_file), 'desc', hash_value='old_hash')
        tree = PictureReferenceTree.__new__(PictureReferenceTree)
        tree.selected_items = lambda: [picture]

        tree._recalculate_selected_pic_hash()

        expected_hash = hash_picture(str(img_file))
        assert picture.hash == expected_hash
        assert saved == [picture]

    def test_picture_group_assignment_preserves_ancestors(self, monkeypatch):
        """Repeated saves retain ancestors added for a selected child group."""
        picture = Picture(7, 'pic7', '/tmp/pic7.jpg', 'desc')
        root = Group(1, 'root', '')
        child = Group(2, 'child', '', parent=root)
        added = []
        removed = []

        monkeypatch.setattr(uipictures_module, 'retrieve_groups_for_picture',
                            lambda _picture: added_groups())
        monkeypatch.setattr(uipictures_module, 'add_picture_to_group',
                            lambda group, _picture: added.append(group.key))
        monkeypatch.setattr(uipictures_module, 'remove_picture_from_group',
                            lambda group, _picture: removed.append(group.key))

        def added_groups():
            return [root, child] if added else []

        editor = object.__new__(uipictures_module.PictureMetadataEditor)
        editor.picture = picture
        editor.grp_selector = type('Selector', (), {
            'selected_items': lambda _self: [child]
        })()

        editor._update_groups()
        editor._update_groups()

        assert set(added) == {1, 2}
        assert removed == []

    def test_mass_picture_group_assignment_preserves_ancestors(self, monkeypatch):
        """Mass assignment does not remove implicit group ancestors."""
        pictures = [Picture(7, 'pic7', '/tmp/pic7.jpg', 'desc'),
                    Picture(8, 'pic8', '/tmp/pic8.jpg', 'desc')]
        root = Group(1, 'root', '')
        child = Group(2, 'child', '', parent=root)
        added = []
        removed = []

        monkeypatch.setattr(uipictures_module, 'add_picture_to_group',
                            lambda group, picture: added.append(
                                (group.key, picture.key)))
        monkeypatch.setattr(uipictures_module, 'remove_picture_from_group',
                            lambda group, picture: removed.append(
                                (group.key, picture.key)))
        monkeypatch.setattr(uipictures_module, 'save_picture',
                            lambda _picture: None)

        editor = object.__new__(uipictures_module.PictureMetadataEditor)
        editor.picture = None
        editor.picture_set = pictures
        editor._original_common_tags = []
        editor._original_common_groups = []
        editor.tag_selector = type('Selector', (), {
            'selected_items': lambda _self: []
        })()
        editor.grp_selector = type('Selector', (), {
            'selected_items': lambda _self: [child]
        })()

        editor._save()

        assert set(added) == {(2, 7), (1, 7), (2, 8), (1, 8)}
        assert removed == []

    def test_recalculate_hash_context_menu_entry(self):
        """PictureReferenceTree context menu should include recalculate hash."""
        import tkinter as tk
        root = tk.Tk()
        root.withdraw()
        try:
            tree = PictureReferenceTree(root)
            labels = [tree.menu.entrycget(i, 'label')
                      for i in range(tree.menu.index('end') + 1)]
            assert 'Recalculate hash' in labels
        finally:
            root.destroy()

    def test_application_set_title_uses_tk_method(self):
        """Application title assignment must preserve the Tk title method."""

        class MasterStub:
            def __init__(self):
                self.seen_title = None

            def title(self, title):
                self.seen_title = title

        app = Application.__new__(Application)
        app.master = MasterStub()

        app.set_title('My new title')

        assert 'My new title' == app.master.seen_title

    def assign_tags(self):
        """Test setting of tags vector."""
        pic1 = Picture(1, 'pic1', '/com/stbraun/pic1.jpg', 'Picture 1')
        tag1 = Tag(1, 'tag1', 'Tag 1', None)
        tag2 = Tag(2, 'tag2', 'Tag 2', None)
        tags = [tag1, tag2]
        pic1.tags = tags
        assert 2 == len(pic1), 'Two tags assigned.'
        pic1.tags = []
        assert 0 == len(pic1), 'No tags assigned.'
        pic1.tags = (tag1, )
        assert 1 == len(pic1), 'One tags assigned.'
        pic1.tags = None
        assert 0 == len(pic1), 'No tags assigned.'
