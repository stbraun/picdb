# coding=utf-8
"""
Tak management.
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
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
# IN THE SOFTWARE.

import logging
import tkinter as tk
from tkinter import ttk
from tkinter import messagebox

from .tag import Tag
from .tagservices import retrieve_tags_by_name_segment, retrieve_tag_by_key, \
    get_all_tags, delete_tag, save_tag as save_tag_
from .uimasterdata import HierarchicalTreeView, FilteredTreeView
from .selector import Selector
from .uicommon import tag_all_children
from .persistence import UnknownEntityException
from .pictureservices import retrieve_pictures_by_tag, save_picture


class TagManagement(ttk.Frame):
    """Manage tag master data."""

    def __init__(self, master):
        super().__init__(master)
        self.logger = logging.getLogger('picdb.ui')
        self.logger.info("Creating Tag Management UI")
        self.content_frame = None
        self.control_frame = None
        self.filter_tree = None
        self.editor = None
        self._tags_loaded = False
        self.create_widgets()
        # add key bindings: use self as (tk-)tag to bind a listener also to all
        # children widgets
        tag_all_children(self, self)
        self.bind('<Meta_L>s', self._save_tag)
        self.bind('<Meta_L>n', self._add_tag)
        self.bind('<Visibility>', self._visibility_changed)

    def _save_tag(self, _):
        self.save_tag()
        return "break"

    def _add_tag(self, _):
        self.add_tag()
        return "break"

    def create_widgets(self):
        """Create widgets for view."""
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
        self.filter_tree = TagFilteredTreeView(self.content_frame)
        self.filter_tree.grid(row=0, column=0,
                              sticky=(tk.W, tk.N, tk.E, tk.S))
        self.filter_tree.bind(self.filter_tree.EVT_ITEM_SELECTED,
                              self.item_selected)
        self.filter_tree.bind(self.filter_tree.EVT_ITEM_DELETED,
                              self._item_deleted)
        self.editor = TagEditor(self.content_frame)
        self.editor.grid(row=0, column=1, sticky=(tk.N, tk.E, tk.W))

    def create_control_frame(self):
        """Create the control frame."""
        self.control_frame = ttk.Frame(self, borderwidth=2, relief=tk.GROOVE)
        self.columnconfigure(0, weight=1)
        load_button = ttk.Button(self.control_frame, text='load tags',
                                 command=self.load_tags)
        load_button.grid(row=0, column=0, sticky=(tk.W, tk.N))
        add_button = ttk.Button(self.control_frame, text='add tag',
                                command=self.add_tag)
        add_button.grid(row=0, column=1, sticky=(tk.W, tk.N))
        save_button = ttk.Button(self.control_frame, text='save tag',
                                 command=self.save_tag)
        save_button.grid(row=0, column=2, sticky=(tk.W, tk.N))

    def _visibility_changed(self, _event=None):
        """Defer the database-backed tag tree load until the panel is shown."""
        if not self._tags_loaded:
            self._tags_loaded = True
            self.load_tags()

    def load_tags(self):
        """Load a bunch of tags from database."""
        self.filter_tree.load_items()

    def add_tag(self):
        """Push an empty tag to editor."""
        tag_ = Tag(None, '', '')
        self.editor.tag = tag_

    def save_tag(self):
        """Save the tag currently in editor."""
        tag_ = self.editor.tag
        if tag_ is not None:
            save_tag_(tag_)
        self.load_tags()
        self.editor.tag = retrieve_tag_by_key(tag_.key)

    def item_selected(self, _):
        """An item in the tree view was selected."""
        items = self.filter_tree.selected_items()
        self.logger.info('Selected tags: %s', str(items))
        if items:
            tag = items[0]
            self.editor.tag = tag

    def _item_deleted(self, _):
        """An item was deleted. Clear editor."""
        self.editor.clear()


class TagFilteredTreeView(FilteredTreeView):
    """Provide a tag tree and selection panel."""

    def __init__(self, master, **kwargs):
        self.logger = logging.getLogger('picdb.ui')
        self.name_filter_var = tk.StringVar()
        self.description_filter_var = tk.StringVar()
        self.limit_var = tk.IntVar()
        super().__init__(master, TagTree.create_instance_change_parent,
                         **kwargs)
        self.name_filter_var.set('%')
        self.description_filter_var.set('%')
        self.name_filter_entry = None
        self.limit_var.set(self.limit_default)

    def _create_filter_frame(self):
        self.filter_frame = ttk.Frame(self)
        self.filter_frame.rowconfigure(0, weight=1)
        self.filter_frame.rowconfigure(1, weight=1)
        self.filter_frame.rowconfigure(2, weight=0)
        self.filter_frame.rowconfigure(3, weight=0)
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
        self.toggle_button = ttk.Button(
            self.filter_frame, text='unfold',
            command=lambda: self._toggle_tree_state(self.tree,
                                                     self.toggle_button))
        self.toggle_button.grid(row=3, column=1, sticky=(tk.W,), pady=(4, 0))

    def selected_items(self):
        """Provide list of tags selected in tree.

        :return: selected tags
        :rtype: list(Tag)
        """
        return self.tree.selected_items()

    def _retrieve_items(self):
        """Retrieve all tags that match the current filter criteria.

        The filter tree below the panel should render the matching node set as
        a hierarchy and expose the full descendant structure already returned
        by the database query, rather than force a root-only materialization.
        """
        name_filter = self.name_filter_var.get()
        description_filter = getattr(self, 'description_filter_var', None)
        description_filter = (description_filter.get()
                              if description_filter is not None else '%')
        limit = self.limit_var.get()
        if description_filter == '%':
            tags = retrieve_tags_by_name_segment(name_filter, limit)
        else:
            tags = retrieve_tags_by_name_segment(name_filter, limit,
                                                 description_filter)
        return tags


class TagTree(HierarchicalTreeView):
    """A tree handling tags."""

    def __init__(self, master, tree_only=False, **kwargs):
        self.tree_only = tree_only
        columns = () if tree_only else ('description',)
        super().__init__(master, columns=columns, **kwargs)
        self._lazy_child_loader = self._load_lazy_children
        if not tree_only:
            self.heading('description', text='Description')

    def _load_lazy_children(self, parent_key):
        """Return all tags whose parent matches the requested node key.

        Root tags are inserted when we load the filtered tree. Child tags are
        fetched only after the user opens a parent branch.
        """
        try:
            parent = retrieve_tag_by_key(int(parent_key))
        except (TypeError, ValueError, UnknownEntityException):
            return []
        return [tag for tag in get_all_tags()
                if tag.parent is not None
                and tag.parent.key == parent.key]

    @classmethod
    def create_instance(cls, master, tree_only=False,
                        **kwargs):  # pylint: disable=W0221
        """Factory method."""
        return TagTree(master, tree_only, **kwargs)

    @classmethod
    def create_instance_change_parent(cls, master, tree_only=False, **kwargs):
        """Factory method."""
        return TagTree(master, tree_only, allow_change_parent=True, **kwargs)

    def _additional_values(self, item):
        return () if self.tree_only else (item.description,)

    def selected_items(self):
        """Provide list of tags selected in tree.

        :return: selected tags
        :rtype: list(Tag)
        """
        item_ids = self.selection()
        tags = [retrieve_tag_by_key(int(item_id))
                for item_id in item_ids]
        return tags

    def _is_less(self, item, key):
        return item.name < retrieve_tag_by_key(int(key)).name

    def _dnd_action(self, start_item, target_item):
        """Set target_item as parent of start_item.

        :param start_item: item which is dragged
        :type start_item: str
        :param target_item: item to drop on
        :type target_item: str
        """
        try:
            start_item_ = retrieve_tag_by_key(int(start_item))
            target_item_ = retrieve_tag_by_key(int(target_item))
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
            self._save_with_parent(start_item_, target_item_, save_tag_)
            index = self._determine_index_for_insert(start_item_)
            self.move(start_item, target_item, index)

    def _delete_items(self, items, delete_file=False):
        """Delete given tags.

        :param items: tags to delete.
        :type items: [Tag]
        :param delete_file: unused, tags have no associated files.
        :type delete_file: bool
        """
        all_tags = get_all_tags()
        child_map = {}
        for tag in all_tags:
            if tag.parent is not None:
                child_map.setdefault(tag.parent.key, []).append(tag)

        def collect_tag_chain(tag_):
            result = [tag_]
            for child in child_map.get(tag_.key, []):
                result.extend(collect_tag_chain(child))
            return result

        for tag_ in items:
            # Descendants must be deleted before their ancestors, otherwise
            # the tags.parent foreign key constraint rejects the delete.
            tags_to_delete = reversed(collect_tag_chain(tag_))
            for tag in tags_to_delete:
                pics = retrieve_pictures_by_tag(tag)
                for pic in pics:
                    pic.remove_tag(tag)
                    save_picture(pic)
                delete_tag(tag)

    def _unlink_from_parent(self):
        """Unlink selected tag from parent tag."""
        tags = self.selected_items()
        for tag_ in tags:
            self._save_with_parent(tag_, None, save_tag_)
            index = self._determine_index_for_insert(tag_)
            self.move(tag_.key, '', index)


class TagEditor(ttk.LabelFrame):
    """Editor for Tag objects."""

    def __init__(self, master, text='Edit tag'):
        super().__init__(master, text=text)
        self.tag_ = None
        self.id_var = tk.IntVar()
        self.name_var = tk.StringVar()
        self.description_var = tk.StringVar()
        self.name_entry = None
        self.create_widgets()

    def create_widgets(self):
        """Create widgets for view."""
        self.rowconfigure(0, weight=0)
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

    @property
    def tag(self):
        """Get tag from editor."""
        if self.tag_ is not None:
            self.tag_.name = self.name_var.get()
            self.tag_.description = self.description_var.get()
        return self.tag_

    @tag.setter
    def tag(self, tag_):
        """Set tag into editor."""
        self.tag_ = tag_
        if tag_ is None:
            self.id_var.set(0)
            self.name_var.set('')
            self.description_var.set('')
        else:
            self.id_var.set(tag_.key)
            self.name_var.set(tag_.name)
            self.description_var.set(tag_.description)
        self.name_entry.focus()

    def clear(self):
        """Clear editor."""
        self.tag_ = None


class TagSelector(Selector):
    """Provide a selector component for tags."""

    def __init__(self, master, **kwargs):
        left_tree_options = kwargs.pop('left_tree_options', None)
        if left_tree_options is None:
            left_tree_options = {'open_items': True}
        else:
            left_tree_options = dict(left_tree_options)
            left_tree_options.setdefault('open_items', True)
        kwargs['left_tree_options'] = left_tree_options
        super().__init__(master, TagTree.create_instance,
                         TagTree.create_instance, **kwargs)
        self._allowed_tag_keys = set()

    def _allow_keys_from_tags(self, tags):
        """Return the selected tag key plus the ancestor chain to root."""
        allowed = set()
        for tag in tags:
            cur = tag
            while cur is not None:
                allowed.add(cur.key)
                cur = cur.parent
        return allowed

    def _right_tags_from_chain(self, tags):
        """Return selected tags and the ancestor chain to the top-level tag."""
        seen = set()
        ordered = []
        for tag in tags:
            cur = tag
            while cur is not None:
                if cur.key not in seen:
                    seen.add(cur.key)
                    ordered.append(cur)
                cur = cur.parent
        return ordered

    def _tag_keys_to_remove(self, tags, all_tags=None):
        """Return all tag keys affected by removing the selected hierarchy node.

        Removing a parent tag removes its full descendant subtree. Removing a
        leaf removes its ancestor chain until an ancestor still has another
        sibling branch, so the remaining hierarchy remains intact.
        """
        if all_tags is None:
            all_tags = get_all_tags()
        children_by_parent = {}
        for tag in all_tags:
            if tag.parent is not None:
                children_by_parent.setdefault(tag.parent.key, []).append(tag)

        keys_to_remove = set()
        for tag in tags:
            stack = [tag]
            while stack:
                current = stack.pop()
                keys_to_remove.add(current.key)
                stack.extend(children_by_parent.get(current.key, []))

            current_tag = tag
            while current_tag.parent is not None:
                parent = current_tag.parent
                siblings = [
                    child for child in children_by_parent.get(parent.key, [])
                    if child.key != current_tag.key
                    and child.key not in keys_to_remove
                ]
                if siblings:
                    break
                keys_to_remove.add(parent.key)
                current_tag = parent
        return keys_to_remove

    def _remove_item(self):
        """Remove selected tags with hierarchy-aware cleanup semantics."""
        items = self.right.selected_items()
        self.logger.info('remove item: %s', str(items))
        keys_to_remove = set()
        for item in items:
            keys_to_remove.update(self._tag_keys_to_remove([item]))
        for key in sorted(keys_to_remove, key=int):
            # Discard unconditionally: ttk's delete() cascades to descendant
            # tree items, so exists() may already be False for them here.
            self._selected_keys.discard(key)
            if self.right.exists(str(key)):
                self.right.delete(str(key))
        self._call_listeners(self.EVT_ITEM_UNASSIGNED, items)

    def selected_items(self):
        """Return the tags present in the selector's right-hand tree."""
        return [retrieve_tag_by_key(key) for key in self.selected_keys()]

    def excluded_items(self):
        """Return explicitly excluded tags."""
        return [retrieve_tag_by_key(key) for key in self.excluded_keys()]

    def load_items(self, picture_tags, excluded_tags=None):
        # pylint: disable=W0221
        """Load items into selector.

        :param picture_tags: list of tags already assigned to picture.
        :type picture_tags: [Tag]
        :param excluded_tags: tags excluded by the search filter.
        :type excluded_tags: [Tag]
        """
        self._allowed_tag_keys = self._allow_keys_from_tags(picture_tags)
        all_tags = get_all_tags()
        right_tags = self._right_tags_from_chain(picture_tags)
        self.init_trees(all_tags, right_tags, excluded_tags, picture_tags)
