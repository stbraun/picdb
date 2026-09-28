# coding=utf-8
"""
Series management.
"""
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

import logging
import tkinter as tk
from tkinter import messagebox
from tkinter import ttk

from .groupservices import delete_group, retrieve_groups_by_name_segment, \
    retrieve_group_by_key, get_all_groups, \
    save_group as save_group_, create_group
from .persistence import UnknownEntityException
from .selector import Selector
from .uitags import TagSelector
from .uicommon import tag_all_children
from .uimasterdata import HierarchicalTreeView, FilteredTreeView


class GroupManagement(ttk.Frame):
    """Manage picture groups master data."""

    def __init__(self, master):
        super().__init__(master)
        self.logger = logging.getLogger('picdb.ui')
        self.logger.info("Creating GroupManagement UI")
        self.content_frame = None
        self.control_frame = None
        self.filter_tree = None
        self.editor = None
        self._groups_loaded = False
        self.create_widgets()
        self.bind('<Meta_L>s', self._save_group)
        self.bind('<Meta_L>n', self._add_group)
        # add key bindings: use self as (tk-)tag to bind a listener also to all
        # children widgets
        tag_all_children(self, self)
        self.bind('<Meta_L>s', self._save_group)
        self.bind('<Meta_L>n', self._add_group)
        self.bind('<Visibility>', self._visibility_changed)

    def _save_group(self, _):
        self.save_group()
        return "break"

    def _add_group(self, _):
        self.add_group()
        return "break"

    def create_widgets(self):
        """Create the widgets for the view."""
        self.rowconfigure(0, weight=1)
        self.columnconfigure(0, weight=1)
        self.create_content_frame()
        self.content_frame.grid(row=0, column=0,
                                sticky=(tk.W, tk.N, tk.E, tk.S))
        self.create_control_frame()
        self.control_frame.grid(row=1, column=0,
                                sticky=(tk.W, tk.N, tk.E, tk.S))

    def create_content_frame(self):
        """Create the content frame."""
        self.content_frame = ttk.Frame(self)
        self.content_frame.rowconfigure(0, weight=1)
        self.content_frame.columnconfigure(0, weight=1)
        self.content_frame.columnconfigure(1, weight=1)
        self.filter_tree = GroupFilteredTreeView(self.content_frame)
        self.filter_tree.grid(row=0, column=0,
                              sticky=(tk.W, tk.N, tk.E, tk.S))
        self.filter_tree.bind(self.filter_tree.EVT_ITEM_SELECTED,
                              self.item_selected)
        self.filter_tree.bind(self.filter_tree.EVT_ITEM_DELETED,
                              self._item_deleted)
        self.editor = GroupEditor(self.content_frame)
        self.editor.grid(row=0, column=1, sticky=(tk.N, tk.S, tk.E, tk.W))

    def create_control_frame(self):
        """Create the control frame.

        :return: control frame
        :rtype: ttk.Frame
        """
        self.control_frame = ttk.Frame(self, borderwidth=2, relief=tk.GROOVE)
        self.control_frame.grid(row=1, column=0,
                                sticky=(tk.W, tk.N, tk.E, tk.S))
        self.columnconfigure(0, weight=1)
        load_button = ttk.Button(self.control_frame, text='load groups',
                                 command=self.load_groups)
        load_button.grid(row=0, column=0, sticky=(tk.W, tk.N))
        add_button = ttk.Button(self.control_frame, text='add group',
                                command=self.add_group)
        add_button.grid(row=0, column=1, sticky=(tk.W, tk.N))
        save_button = ttk.Button(self.control_frame, text='save group',
                                 command=self.save_group)
        save_button.grid(row=0, column=2, sticky=(tk.W, tk.N))

    def _visibility_changed(self, _event=None):
        """Defer the database-backed group tree load until the panel is shown."""
        if not self._groups_loaded:
            self._groups_loaded = True
            self.load_groups()

    def load_groups(self):
        """Load a bunch of groups from database."""
        self.filter_tree.load_items()

    def add_group(self):
        """Push an empty group to editor."""
        group_ = create_group(None, '', '')
        self.editor.group = group_

    def save_group(self):
        """Save the group currently in editor."""
        group_ = self.editor.group
        if group_ is not None:
            save_group_(group_)
        self.load_groups()  # refresh tree
        self.editor.group = retrieve_group_by_key(group_.key)

    def item_selected(self, _):
        """An item in the tree view was selected."""
        items = self.filter_tree.selected_items()
        if items:
            group_ = items[0]
            # This loads the pictures for this group. Just to be sure that save
            # will work.
            # As soon as we can edit the pictures of a group here we will need
            # this call anyway.
            pics = group_.pictures
            self.logger.debug('Pictures of group %s: %s.', group_.name,
                              str(pics))
            self.editor.group = group_

    def _item_deleted(self, _):
        """An item was deleted. Clear editor."""
        self.editor.clear()


class GroupFilteredTreeView(FilteredTreeView):
    """Provide a group tree and selection panel."""

    def __init__(self, master, **kwargs):
        self.logger = logging.getLogger('picdb.ui')
        self.name_filter_var = tk.StringVar()
        self.description_filter_var = tk.StringVar()
        self.limit_var = tk.IntVar()
        super().__init__(master, GroupTree.create_instance_change_parent,
                         **kwargs)
        self.name_filter_var.set('%')
        self.description_filter_var.set('%')
        self.name_filter_entry = None
        self.limit_var.set(self.limit_default)

    def _create_filter_frame(self):
        self.filter_frame = ttk.Frame(self)
        self.filter_frame.rowconfigure(0, weight=1)
        self.filter_frame.rowconfigure(1, weight=1)
        self.filter_frame.rowconfigure(2, weight=1)
        self.filter_frame.rowconfigure(3, weight=0)
        self.filter_frame.rowconfigure(4, weight=0)
        self.filter_frame.rowconfigure(5, weight=0)
        self.filter_frame.columnconfigure(0, weight=0)
        self.filter_frame.columnconfigure(1, weight=1)
        lbl_filter = ttk.Label(self.filter_frame, text='Filter on name')
        lbl_filter.grid(row=0, column=0, sticky=tk.E)
        self.name_filter_entry = ttk.Entry(self.filter_frame,
                                           textvariable=self.name_filter_var)
        self.name_filter_entry.grid(row=0, column=1, sticky=(tk.W, tk.E,))
        lbl_description_filter = ttk.Label(self.filter_frame,
                                           text='Filter on description')
        lbl_description_filter.grid(row=1, column=0, sticky=tk.E)
        self.description_filter_entry = ttk.Entry(
            self.filter_frame, textvariable=self.description_filter_var)
        self.description_filter_entry.grid(row=1, column=1,
                                           sticky=(tk.W, tk.E,))
        lbl_limit = ttk.Label(self.filter_frame, text='Max. number of records')
        lbl_limit.grid(row=2, column=0, sticky=tk.E)
        self.limit_entry = ttk.Entry(self.filter_frame,
                                     textvariable=self.limit_var,
                                     width=5,
                                     validate='focusout',
                                     validatecommand=self._validate_limit)
        self.limit_entry.grid(row=2, column=1, sticky=(tk.W,))
        lbl_tags = ttk.Label(self.filter_frame, text='Filter by tags')
        lbl_tags.grid(row=3, column=0, sticky=tk.NE)
        self.tag_selector = TagSelector(
            self.filter_frame,
            left_tree_options={'open_items': True},
            text='Tags')
        self.tag_selector.grid(row=3, column=1, sticky=(tk.W, tk.E, tk.N, tk.S))
        self.tag_selector.load_items([])
        reset_button = ttk.Button(self.filter_frame, text='Reset selection',
                                  command=self._reset_selection)
        reset_button.grid(row=4, column=1, sticky=(tk.W,), pady=(4, 0))
        self.toggle_button = ttk.Button(
            self.filter_frame, text='unfold',
            command=lambda: self._toggle_tree_state(self.tree,
                                                     self.toggle_button))
        self.toggle_button.grid(row=5, column=1, sticky=(tk.W,), pady=(4, 0))

    def selected_items(self):
        """Provide list of groups selected in tree.

        :return: selected groups
        :rtype: [Group]
        """
        return self.tree.selected_items()

    def _retrieve_items(self):
        """Retrieve all groups that match the active filter criteria.

        The filter view is expected to show every matching node and the
        matching descendant branch that the database query already identified,
        not a pruned root-only list. The tree insertion routine will arrange
        the parent/child structure from the object graph itself.

        :return: groups as selected by filter criteria.
        :rtype: [Group]
        """
        name_filter = self.name_filter_var.get()
        description_filter = getattr(self, 'description_filter_var', None)
        description_filter = (description_filter.get()
                      if description_filter is not None else '%')
        limit = self.limit_var.get()
        tags = self.tag_selector.selected_items() if hasattr(self, 'tag_selector') else []
        if hasattr(self, 'tree') and hasattr(self.tree, 'set_tag_filter'):
            self.tree.set_tag_filter(tags)
        if description_filter == '%':
            groups = retrieve_groups_by_name_segment(name_filter, limit, tags)
        else:
            groups = retrieve_groups_by_name_segment(
                name_filter, limit, tags, description_filter)
        return groups

    def _reset_selection(self):
        """Reset group filter criteria to defaults."""
        self.name_filter_var.set('%')
        self.description_filter_var.set('%')
        self.limit_var.set(self.limit_default)
        if hasattr(self, 'tag_selector'):
            self.tag_selector.load_items([])
        self.load_items()


class GroupTree(HierarchicalTreeView):
    """A tree handling picture groups."""

    def __init__(self, master, tree_only=False, **kwargs):
        self.tree_only = tree_only
        columns = () if tree_only else ('description',)
        super().__init__(master, columns=columns, **kwargs)
        self._lazy_child_loader = self._load_lazy_children
        self._active_tag_filter = []
        if not tree_only:
            self.heading('description', text='Description')

    def set_tag_filter(self, tags):
        """Set the tags that lazily-loaded children must all carry.

        Without this, opening a branch would reveal every child group,
        including ones that do not satisfy the active tag filter.

        :param tags: tags that must all be assigned to a child to show it.
        :type tags: [Tag]
        """
        self._active_tag_filter = tags or []

    def _load_lazy_children(self, parent_key):
        """Return all groups whose parent matches the requested node key.

        This lets the tree display top-level items first and materialize the
        rest only when an end-user opens a branch.
        """
        try:
            parent = retrieve_group_by_key(int(parent_key))
        except (TypeError, ValueError, UnknownEntityException):
            return []
        children = [group for group in get_all_groups()
                    if group.parent is not None
                    and group.parent.key == parent.key]
        if self._active_tag_filter:
            required_keys = {tag.key for tag in self._active_tag_filter}
            children = [group for group in children
                        if required_keys.issubset(
                            {tag.key for tag in group.tags})]
        return children

    @classmethod
    def create_instance(cls, master, tree_only=False,
                        **kwargs):  # pylint: disable=W0221
        """Factory method."""
        return GroupTree(master, tree_only, **kwargs)

    @classmethod
    def create_instance_change_parent(cls, master, tree_only=False, **kwargs):
        """Factory method."""
        return GroupTree(master, tree_only, allow_change_parent=True, **kwargs)

    def _additional_values(self, item):
        return () if self.tree_only else (item.description,)

    def selected_items(self):
        """Provide list of groups selected in tree.

        :return: selected group
        :rtype: [Group]
        """
        item_ids = self.selection()
        groups = [retrieve_group_by_key(int(item_id))
                  for item_id in item_ids]
        return groups

    def _is_less(self, item, key):
        return item.name < retrieve_group_by_key(int(key)).name

    def _dnd_action(self, start_item, target_item):
        """Set target_item as parent of start_item.

        :param start_item: item which is dragged
        :type start_item: str
        :param target_item: item to drop on
        :type target_item: str
        """
        try:
            start_item_ = retrieve_group_by_key(int(start_item))
            target_item_ = retrieve_group_by_key(int(target_item))
        except UnknownEntityException:
            msg_tmpl = "Invalid items for drag 'n' drop: {} --> {}"
            messagebox.showwarning(
                title='Drag and drop',
                message=msg_tmpl.format(start_item, target_item))
        except ValueError:
            # This will be raised if an item was dropped outside the tree view.
            # We tolerate this as cancel dragging.
            pass
        else:
            self._save_with_parent(start_item_, target_item_, save_group_)
            index = self._determine_index_for_insert(start_item_)
            self.move(start_item, target_item, index)

    def _delete_items(self, items, delete_file=False):
        """Delete given groups.

        :param items: groups to delete.
        :type items: [Group]
        :param delete_file: unused, groups have no associated files.
        :type delete_file: bool
        """
        def depth(group_):
            level = 0
            while group_.parent is not None:
                level += 1
                group_ = group_.parent
            return level

        # Delete descendants first so a parent selected together with its
        # children is childless by the time it is deleted.
        for group_ in sorted(items, key=depth, reverse=True):
            delete_group(group_)

    def _unlink_from_parent(self):
        """Unlink selected groups from parent group."""
        groups = self.selected_items()
        for group_ in groups:
            self._save_with_parent(group_, None, save_group_)
            index = self._determine_index_for_insert(group_)
            self.move(group_.key, '', index)


class GroupEditor(ttk.LabelFrame):
    """Editor for Group objects."""

    def __init__(self, master, text='Edit group'):
        super().__init__(master, text=text)
        self.group_ = None
        self.id_var = tk.IntVar()
        self.name_var = tk.StringVar()
        self.description_var = tk.StringVar()
        self.name_entry = None
        self.create_widgets()
        self.tag_selector.bind(self.tag_selector.EVT_ITEM_ASSIGNED,
                               self._tag_changed)
        self.tag_selector.bind(self.tag_selector.EVT_ITEM_UNASSIGNED,
                               self._tag_changed)

    def create_widgets(self):
        """Create the widgets for the view."""
        self.rowconfigure(0, weight=0)
        self.rowconfigure(1, weight=0)
        self.rowconfigure(2, weight=0)
        self.rowconfigure(3, weight=1)
        self.columnconfigure(1, weight=1)
        ttk.Label(self, text='id').grid(row=0, column=0, sticky=tk.E)
        ttk.Label(self, text='name').grid(row=1, column=0, sticky=tk.E)
        ttk.Label(self, text='description').grid(row=2, column=0, sticky=tk.E)
        ttk.Entry(self, textvariable=self.id_var,
                  state='readonly').grid(row=0, column=1, sticky=tk.W)
        self.name_entry = ttk.Entry(self, textvariable=self.name_var)
        self.name_entry.grid(row=1, column=1, sticky=(tk.E, tk.W))
        ttk.Entry(self,
                  textvariable=self.description_var).grid(row=2,
                                                          column=1,
                                                          sticky=(tk.E, tk.W))
        self.tag_selector = TagSelector(self, text='Tags',
                                         left_tree_options={'open_items': True})
        self.tag_selector.grid(row=3, column=0, columnspan=2,
                               sticky=(tk.W, tk.E, tk.N, tk.S))

    @property
    def group(self):
        """Update group with values from editor and return it."""
        if self.group_ is not None:
            self.group_.name = self.name_var.get()
            self.group_.description = self.description_var.get()
            self.group_.tags = self.tag_selector.selected_items()
        return self.group_

    @group.setter
    def group(self, group_):
        """Put group attributes into editor or create a new group object if
        group_ is None."""
        self.group_ = group_
        if group_ is None:
            self.id_var.set(0)
            self.name_var.set('')
            self.description_var.set('')
            self.tag_selector.load_items([])
        else:
            self.id_var.set(group_.key)
            self.name_var.set(group_.name)
            self.description_var.set(group_.description)
            self.tag_selector.load_items(group_.tags)
        self.name_entry.focus()

    def clear(self):
        """Remove group from editor."""
        self.group_ = None

    def _tag_changed(self, _):
        """Persist tag assignment changes for existing groups."""
        if self.group_ is None:
            return
        self.group_.tags = self.tag_selector.selected_items()
        if self.group_.key is not None:
            save_group_(self.group_)


class GroupSelector(Selector):
    """Provide a selector component for groups."""

    def __init__(self, master, **kwargs):
        left_tree_options = kwargs.pop('left_tree_options', None)
        if left_tree_options is None:
            left_tree_options = {'open_items': True}
        else:
            left_tree_options = dict(left_tree_options)
            left_tree_options.setdefault('open_items', True)
        kwargs['left_tree_options'] = left_tree_options
        super().__init__(master, GroupTree.create_instance,
                         GroupTree.create_instance,
                         **kwargs)
        self._allowed_group_keys = set()

    def _allow_keys_from_groups(self, groups):
        """Return the selected group key plus ancestors up to root."""
        allowed = set()
        for group in groups:
            cur = group
            while cur is not None:
                allowed.add(cur.key)
                cur = cur.parent
        return allowed

    def _right_groups_from_chain(self, groups):
        """Return the selected groups plus the ancestor chain to root.

        This mirrors the right-hand selector semantics: the right pane must
        show the moved nodes together with the lineage that makes the tree
        understandable, while the left pane remains the complete hierarchy.
        """
        seen = set()
        ordered = []
        for group in groups:
            cur = group
            while cur is not None:
                if cur.key not in seen:
                    seen.add(cur.key)
                    ordered.append(cur)
                cur = cur.parent
        return ordered

    def selected_items(self):
        """Return the groups present in the selector's right-hand tree."""
        return [retrieve_group_by_key(key) for key in self.selected_keys()]

    def excluded_items(self):
        """Return explicitly excluded groups."""
        return [retrieve_group_by_key(key) for key in self.excluded_keys()]

    def load_items(self, picture_groups, excluded_groups=None):
        # pylint: disable=W0221
        """Load items into selector.

        :param picture_groups: list of groups already assigned to picture.
        :type picture_groups: [Group]
        :param excluded_groups: groups excluded by the search filter.
        :type excluded_groups: [Group]
        """
        self._allowed_group_keys = self._allow_keys_from_groups(picture_groups)
        all_groups = get_all_groups()
        right_groups = self._right_groups_from_chain(picture_groups)
        self.init_trees(all_groups, right_groups, excluded_groups,
                picture_groups)
