# coding=utf-8
"""Test context menu support for UI tree views."""

import pytest
import tkinter as tk
from tkinter import ttk

import picdb.uigroups as group_ui_module
import picdb.uitags as tag_ui_module
from picdb.persistence import Persistence
from picdb.selector import Selector
from picdb.tag import Tag
from picdb.uimasterdata import PicTreeView, HierarchicalTreeView, FilteredTreeView


def test_pic_treeview_supports_context_menu_bindings():
    root = tk.Tk()
    root.withdraw()
    try:
        tree = PicTreeView(root)
        assert tree.tk.call('bind', tree._w, '<2>')
        assert tree.tk.call('bind', tree._w, '<3>')
        assert tree.tk.call('bind', tree._w, '<Control-Button-1>')
    finally:
        root.destroy()


def test_hierarchical_tree_does_not_materialize_lazy_children_on_add():
    root = tk.Tk()
    root.withdraw()
    try:
        class DummyEntity:
            def __init__(self, key, name, parent=None):
                self.key = key
                self.name = name
                self.parent = parent

        class DummyTree(HierarchicalTreeView):
            def __init__(self, master):
                super().__init__(master, columns=())
                self._lazy_child_loader = lambda parent_key: [
                    DummyEntity(2, 'child', parent=DummyEntity(1, 'parent'))
                ]

            def _delete_items(self, items):
                pass

            def _unlink_from_parent(self):
                pass

            def _is_less(self, item, key):
                return item.name < key

            def _additional_values(self, item):
                return ()

            def selected_items(self):
                return []

        tree = DummyTree(root)
        tree.add_item(DummyEntity(1, 'parent'))
        assert tree.exists(2) is False
    finally:
        root.destroy()


def test_hierarchical_tree_loads_lazy_children_on_open():
    root = tk.Tk()
    root.withdraw()
    try:
        class DummyEntity:
            def __init__(self, key, name, parent=None):
                self.key = key
                self.name = name
                self.parent = parent

        class DummyTree(HierarchicalTreeView):
            def __init__(self, master):
                super().__init__(master, columns=())
                self._lazy_child_loader = lambda parent_key: [
                    DummyEntity(2, 'child', parent=DummyEntity(1, 'parent'))
                ]

            def _delete_items(self, items):
                pass

            def _unlink_from_parent(self):
                pass

            def _is_less(self, item, key):
                return item.name < key

            def _additional_values(self, item):
                return ()

            def selected_items(self):
                return []

        tree = DummyTree(root)
        tree.insert('', 'end', '1', text='parent')
        tree.focus('1')
        tree._on_tree_node_open()
        assert tree.exists('2')
    finally:
        root.destroy()


def test_filtered_tree_toggle_button_tracks_folding_state():
    root = tk.Tk()
    root.withdraw()
    try:
        class DummyFilteredTree(FilteredTreeView):
            def __init__(self, master):
                self.toggle_button = ttk.Button(master, text='unfold')
                self.tree = PicTreeView(master)
                self.tree.insert('', 'end', '1', text='parent')
                self.tree.item('1', open=True)

            def _create_filter_frame(self):
                pass

            def selected_items(self):
                return []

            def _retrieve_items(self):
                return []

        view = DummyFilteredTree(root)
        view._update_toggle_button(view.tree, view.toggle_button)
        assert view.toggle_button.cget('text') == 'fold'

        view._toggle_tree_state(view.tree, view.toggle_button)
        assert view.toggle_button.cget('text') == 'unfold'
    finally:
        root.destroy()


def test_group_filter_query_requires_all_selected_tags():
    db = object.__new__(Persistence)
    db.logger = None

    class DummyTag:
        def __init__(self, key):
            self.key = key

    sql = db._build_group_filter_sql('%', [DummyTag(1), DummyTag(2)], 50)
    assert 'EXISTS (SELECT 1 FROM group2tag gt' in sql
    assert 'AND gt.tag = 1' in sql
    assert 'AND gt.tag = 2' in sql
    assert 'INTERSECT' not in sql
    assert 'LIMIT 50' in sql


def test_group_and_tag_filtered_tree_views_return_all_matching_nodes(monkeypatch):
    class DummyGroup:
        def __init__(self, key, name, parent=None):
            self.key = key
            self.name = name
            self.parent = parent

    class DummyTag:
        def __init__(self, key, name, parent=None):
            self.key = key
            self.name = name
            self.parent = parent

    root = tk.Tk()
    root.withdraw()
    try:
        # Group filtered tree should return the whole filtered hierarchy, not
        # an artificially top-level-only reduction.
        group_view = object.__new__(group_ui_module.GroupFilteredTreeView)
        group_view.name_filter_var = tk.StringVar(root)
        group_view.limit_var = tk.IntVar(root)
        group_view.name_filter_var.set('%')
        group_view.limit_var.set(500)
        group_view.tag_selector = type('DummySelector', (), {
            'selected_items': lambda self: []
        })()

        parent_group = DummyGroup(1, 'parent')
        child_group = DummyGroup(2, 'child', parent=parent_group)
        monkeypatch.setattr(group_ui_module, 'retrieve_groups_by_name_segment',
                            lambda name_filter, limit, tags=None: [parent_group, child_group])
        assert group_view._retrieve_items() == [parent_group, child_group]

        # Tag filtered tree should return all matching nodes and subnodes too.
        tag_view = object.__new__(tag_ui_module.TagFilteredTreeView)
        tag_view.name_filter_var = tk.StringVar(root)
        tag_view.limit_var = tk.IntVar(root)
        tag_view.name_filter_var.set('%')
        tag_view.limit_var.set(500)

        parent_tag = DummyTag(1, 'parent')
        child_tag = DummyTag(2, 'child', parent=parent_tag)
        monkeypatch.setattr(tag_ui_module, 'retrieve_tags_by_name_segment',
                            lambda name_filter, limit: [parent_tag, child_tag])
        assert tag_view._retrieve_items() == [parent_tag, child_tag]
    finally:
        root.destroy()


def test_pic_treeview_delete_dialog_does_not_show_second_confirmation(monkeypatch):
    root = tk.Tk()
    root.withdraw()
    try:
        tree = PicTreeView(root)
        tree.allow_file_delete = True
        created_dialogs = []

        real_toplevel = tk.Toplevel

        def tracking_toplevel(*args, **kwargs):
            dialog = real_toplevel(*args, **kwargs)
            created_dialogs.append(dialog)
            dialog.wait_window = lambda *inner_args, **inner_kwargs: None
            return dialog

        monkeypatch.setattr(tk, 'Toplevel', tracking_toplevel)
        monkeypatch.setattr(tree, '_position_dialog_near_mouse',
                            staticmethod(lambda dialog, widget=None: None))

        assert tree._confirm_delete([object()]) == (False, False)
        assert len(created_dialogs) == 1
    finally:
        root.destroy()


def test_tag_selector_removes_parent_subtree_and_leaf_ancestor_chain():
    class DummyTag:
        def __init__(self, key, name, parent=None):
            self.key = key
            self.name = name
            self.parent = parent

    root = tk.Tk()
    root.withdraw()
    try:
        selector = object.__new__(tag_ui_module.TagSelector)

        root_tag = DummyTag(1, 'root')
        parent_tag = DummyTag(2, 'parent', root_tag)
        child_tag = DummyTag(3, 'child', parent_tag)
        sibling_tag = DummyTag(4, 'sibling', root_tag)
        all_tags = [root_tag, parent_tag, child_tag, sibling_tag]

        removed = selector._tag_keys_to_remove([parent_tag], all_tags)
        assert removed == {2, 3}

        removed = selector._tag_keys_to_remove([child_tag], all_tags)
        assert removed == {3, 2}

        root_only = DummyTag(10, 'root_only')
        parent_only = DummyTag(11, 'parent_only', root_only)
        leaf_only = DummyTag(12, 'leaf_only', parent_only)
        removed = selector._tag_keys_to_remove([leaf_only], [root_only, parent_only, leaf_only])
        assert removed == {10, 11, 12}
    finally:
        root.destroy()


def test_tag_tree_deletes_tag_subtree(monkeypatch):
    class DummyTag:
        def __init__(self, key, name, parent=None):
            self.key = key
            self.name = name
            self.parent = parent

    root = tk.Tk()
    root.withdraw()
    try:
        parent = DummyTag(1, 'parent')
        child = DummyTag(2, 'child', parent)
        grandchild = DummyTag(3, 'grandchild', child)
        deleted = []

        monkeypatch.setattr(tag_ui_module, 'get_all_tags',
                            lambda: [parent, child, grandchild])
        monkeypatch.setattr(tag_ui_module, 'retrieve_pictures_by_tag',
                            lambda tag: [])
        monkeypatch.setattr(tag_ui_module, 'delete_tag',
                            lambda tag: deleted.append(tag.key))

        tag_ui_module.TagTree._delete_items(object.__new__(tag_ui_module.TagTree),
                                           [parent])
        assert deleted == [3, 2, 1]
    finally:
        root.destroy()


def test_tag_tree_persists_picture_tag_removal_for_deleted_subtree(monkeypatch):
    class DummyTag:
        def __init__(self, key, name, parent=None):
            self.key = key
            self.name = name
            self.parent = parent

    class DummyPicture:
        def __init__(self, key, *tags):
            self.key = key
            self.tags = list(tags)

        def remove_tag(self, tag):
            self.tags = [item for item in self.tags if item.key != tag.key]

    root = tk.Tk()
    root.withdraw()
    try:
        parent = DummyTag(1, 'parent')
        child = DummyTag(2, 'child', parent)
        picture = DummyPicture(10, parent, child)
        saved = []

        monkeypatch.setattr(tag_ui_module, 'get_all_tags',
                            lambda: [parent, child])
        monkeypatch.setattr(tag_ui_module, 'retrieve_pictures_by_tag',
                            lambda tag: [picture])
        monkeypatch.setattr(tag_ui_module, 'delete_tag',
                            lambda tag: None)
        monkeypatch.setattr(tag_ui_module, 'save_picture',
                            lambda pic: saved.append(list(pic.tags)))

        tag_ui_module.TagTree._delete_items(object.__new__(tag_ui_module.TagTree),
                                           [parent])

        assert picture.tags == []
        assert len(saved) == 2
        assert saved[0] == [parent]
        assert saved[1] == []
    finally:
        root.destroy()


def test_pic_treeview_centers_delete_dialog_over_parent_window():
    root = tk.Tk()
    root.withdraw()
    try:
        root.geometry('400x300+50+50')
        tree = PicTreeView(root)
        dialog = tk.Toplevel(root)
        try:
            dialog.geometry('200x100')
            dialog.update_idletasks()
            tree._center_dialog(dialog, root)
            dialog.update_idletasks()
            assert abs(dialog.winfo_rootx() + dialog.winfo_width() / 2
                       - (root.winfo_rootx() + root.winfo_width() / 2)) < 150
            assert abs(dialog.winfo_rooty() + dialog.winfo_height() / 2
                       - (root.winfo_rooty() + root.winfo_height() / 2)) < 150
        finally:
            dialog.destroy()
    finally:
        root.destroy()


def test_save_with_parent_restores_parent_when_save_fails():
    """A failed reparent must not leave the cached item modified."""
    old_parent, new_parent = Tag(1, 'old', ''), Tag(2, 'new', '')
    item = Tag(3, 'item', '', parent=old_parent)

    def failing_save(_item):
        raise RuntimeError('refused')

    with pytest.raises(RuntimeError):
        HierarchicalTreeView._save_with_parent(item, new_parent,
                                               failing_save)

    assert item.parent is old_parent
    saved = []
    HierarchicalTreeView._save_with_parent(item, new_parent, saved.append)
    assert item.parent is new_parent and saved == [item]


def test_group_selector_deselect_ancestor_clears_selected_descendants(
        monkeypatch):
    """Removing a group row must drop every selected group below it."""
    class DummyGroup:
        def __init__(self, key, name, parent=None):
            self.key = key
            self.name = name
            self.parent = parent
            self.description = ''

    root = tk.Tk()
    root.withdraw()
    try:
        selector = group_ui_module.GroupSelector(root, allow_exclude=True)
        top = DummyGroup(1, 'top')
        child = DummyGroup(2, 'child', top)
        other = DummyGroup(3, 'other')
        groups = {g.key: g for g in (top, child, other)}
        monkeypatch.setattr(group_ui_module, 'retrieve_group_by_key',
                            lambda key: groups[int(key)])
        selector.init_trees([top, child, other], [top, child], [], [child])
        assert selector.selected_keys() == {2}

        # De-select via the ancestor row shown for context.
        selector.right.selection_set('1')
        selector.right.selected_items = lambda: [top]
        selector._remove_item()
        assert selector.selected_keys() == set()
        assert not selector.right.exists('1')
        assert not selector.right.exists('2')

        # De-select the selected leaf: its context-only ancestor goes too.
        selector.init_trees([top, child, other], [top, child], [], [child])
        selector.right.selected_items = lambda: [child]
        selector._remove_item()
        assert selector.selected_keys() == set()
        assert not selector.right.exists('1')
    finally:
        root.destroy()
