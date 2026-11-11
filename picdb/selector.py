# coding=utf-8
"""
A component for moving items between two tree views.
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

import tkinter as tk
from tkinter import ttk
import logging

from .uicommon import Observable


class Selector(ttk.LabelFrame, Observable):
    """A component for moving items between two tree views."""

    def __init__(self, master, tree_factory_left,
                 tree_factory_right,
                 left_tree_options=None,
                 right_tree_options=None, **kwargs):  # noqa
        self.allow_exclude = kwargs.pop('allow_exclude', False)
        super().__init__(master, **kwargs)
        self.logger = logging.getLogger('picdb.ui')
        # Register observable events
        self.EVT_ITEM_ASSIGNED = '<<ItemAssigned>>'
        self.EVT_ITEM_UNASSIGNED = '<<ItemUnassigned>>'
        Observable.__init__(self, super().bind,
                            {self.EVT_ITEM_ASSIGNED, self.EVT_ITEM_UNASSIGNED})
        self.tree_factory_left = tree_factory_left
        self.tree_factory_right = tree_factory_right
        self._default_left_tree_options = {
            'tree_only': True, 'open_items': False}
        self._default_right_tree_options = {
            'tree_only': True, 'open_items': True}
        self.left = None
        self.left_tree_options = self._default_left_tree_options
        if left_tree_options is not None:
            self.left_tree_options.update(left_tree_options)
        self.right = None
        self.right_tree_options = self._default_right_tree_options
        if right_tree_options is not None:
            self.right_tree_options.update(right_tree_options)
        self.control_frame = None
        self.add_button = None
        self.remove_button = None
        self.left_frame = None
        self.left_toggle_button = None
        self.right_frame = None
        self.right_toggle_button = None
        self.excluded = None
        self.excluded_frame = None
        self.excluded_toggle_button = None
        self._selected_keys = set()
        self._excluded_keys = set()
        self._create_widgets()

    def _create_widgets(self):
        self.rowconfigure(0, weight=1)
        self.columnconfigure(0, weight=1)
        self.columnconfigure(1, weight=0)
        self.columnconfigure(2, weight=1)
        if self.allow_exclude:
            self.columnconfigure(3, weight=1)
        self.left_frame = ttk.Frame(self)
        self.left_frame.rowconfigure(0, weight=0)
        self.left_frame.rowconfigure(1, weight=1)
        self.left_frame.columnconfigure(0, weight=1)
        self.left_toggle_button = ttk.Button(
            self.left_frame, text='unfold',
            command=lambda: self._toggle_tree_state(self.left,
                                                     self.left_toggle_button))
        self.left_toggle_button.grid(row=0, column=0, sticky=(tk.E, tk.W))
        self.left = self.tree_factory_left(self.left_frame,
                                           **self.left_tree_options)
        self.left.grid(row=1, column=0, sticky=(tk.N, tk.S, tk.E, tk.W))
        self.left_frame.grid(row=0, column=0, sticky=(tk.N, tk.S, tk.E, tk.W))

        self.right_frame = ttk.Frame(self)
        self.right_frame.rowconfigure(0, weight=0)
        self.right_frame.rowconfigure(1, weight=1)
        self.right_frame.columnconfigure(0, weight=1)
        self.right_toggle_button = ttk.Button(
            self.right_frame, text='fold',
            command=lambda: self._toggle_tree_state(self.right,
                                                     self.right_toggle_button))
        self.right_toggle_button.grid(row=0, column=0, sticky=(tk.E, tk.W))
        self.right = self.tree_factory_right(self.right_frame,
                                             **self.right_tree_options)
        self.right._lazy_child_loader = None
        self.right.grid(row=1, column=0, sticky=(tk.N, tk.S, tk.E, tk.W))
        self.right_frame.grid(row=0, column=2, sticky=(tk.N, tk.S, tk.E, tk.W))
        if self.allow_exclude:
            self.excluded_frame = ttk.LabelFrame(self, text='Excluded')
            self.excluded_frame.rowconfigure(0, weight=0)
            self.excluded_frame.rowconfigure(1, weight=1)
            self.excluded_frame.columnconfigure(0, weight=1)
            self.excluded_toggle_button = ttk.Button(
                self.excluded_frame, text='fold',
                command=lambda: self._toggle_tree_state(
                    self.excluded, self.excluded_toggle_button))
            self.excluded_toggle_button.grid(
                row=0, column=0, sticky=(tk.E, tk.W))
            self.excluded = self.tree_factory_right(
                self.excluded_frame, **self.right_tree_options)
            self.excluded._lazy_child_loader = None
            self.excluded.grid(
                row=1, column=0, sticky=(tk.N, tk.S, tk.E, tk.W))
            self.excluded_frame.grid(
                row=0, column=3, sticky=(tk.N, tk.S, tk.E, tk.W))
        self.control_frame = self._create_control_frame()
        self.control_frame.grid(row=0, column=1)

    def _create_control_frame(self):
        frame = ttk.Frame(self)
        self.add_button = ttk.Button(frame, text='>',
                                     command=self._add_item,
                                     width=1)
        self.add_button.grid(row=0, column=0)
        self.remove_button = ttk.Button(frame, text='<',
                                        command=self._remove_item,
                                        width=1)
        self.remove_button.grid(row=1, column=0)
        if self.allow_exclude:
            ttk.Button(frame, text='!', command=self._exclude_item,
                       width=1).grid(row=2, column=0)
            ttk.Button(frame, text='x', command=self._remove_excluded_item,
                       width=1).grid(row=3, column=0)
        return frame

    def _iter_tree_items(self, tree, parent=None):
        """Iterate through all items in a tree view."""
        if tree is None:
            return
        for item in tree.get_children(parent):
            yield item
            for child in self._iter_tree_items(tree, item):
                yield child

    def _tree_has_open_items(self, tree):
        """Check whether any tree item is currently expanded."""
        if tree is None:
            return False
        for item in self._iter_tree_items(tree):
            if tree.item(item, 'open'):
                return True
        return False

    def _set_tree_state(self, tree, open_state):
        """Set the expanded/collapsed state for all tree items."""
        if tree is None:
            return
        for item in self._iter_tree_items(tree):
            tree.item(item, open=open_state)

    def _update_toggle_button(self, tree, button):
        """Synchronize the button label with the tree expansion state."""
        if button is None:
            return
        button.configure(text='fold' if self._tree_has_open_items(tree)
                         else 'unfold')

    def _toggle_tree_state(self, tree, button):
        """Toggle all items in the given tree between folded and unfolded."""
        if tree is None:
            return
        should_open = not self._tree_has_open_items(tree)
        self._set_tree_state(tree, should_open)
        self._update_toggle_button(tree, button)

    def bind(self, sequence=None, func=None, add=None):
        """Bind event handlers."""
        Observable.bind(self, sequence, func, add)

    def _add_item(self):
        items = self.left.selected_items()
        self.logger.info('add item: %s', str(items))
        for item in items:
            self._selected_keys.add(item.key)
            self._excluded_keys.discard(item.key)
            if self.allow_exclude and self.excluded.exists(item.key):
                self._remove_excluded_branch(item.key)
            self.right.add_item(item)
        self._call_listeners(self.EVT_ITEM_ASSIGNED, items)

    def _remove_item(self):
        items = self.right.selected_items()
        self.logger.info('remove item: %s', str(items))
        for item in items:
            if self.right.exists(item.key):
                self._remove_selected_branch(item.key)
            else:
                self._selected_keys.discard(item.key)
        self._call_listeners(self.EVT_ITEM_UNASSIGNED, items)

    def _remove_selected_branch(self, key):
        """Remove a selected branch and unused hierarchy-only ancestors.

        The right tree shows selected items together with their ancestor
        chain. Deleting a node cascades to its descendants in the tree, so
        their keys must be dropped from the selection as well; otherwise
        they would still be applied as filter although no longer visible.
        """
        descendants = list(self._iter_tree_items(self.right, key))
        for branch_key in [key] + descendants:
            self._selected_keys.discard(int(branch_key))
        parent = self.right.parent(key)
        self.right.delete(key)

        while parent:
            try:
                parent_key = int(parent)
            except (TypeError, ValueError):
                break
            if parent_key in self._selected_keys:
                break
            if self.right.get_children(parent):
                break
            next_parent = self.right.parent(parent)
            self.right.delete(parent)
            parent = next_parent

    def _exclude_item(self):
        """Move selected available items to the excluded tree."""
        items = self.left.selected_items()
        for item in items:
            self._selected_keys.discard(item.key)
            if self.right.exists(item.key):
                self.right.delete(item.key)
            self.excluded.add_item(item)
            self._excluded_keys.add(item.key)
        self._call_listeners(self.EVT_ITEM_ASSIGNED, items)

    def _remove_excluded_item(self):
        """Remove selected items from the excluded tree."""
        items = self.excluded.selected_items()
        for item in items:
            self._remove_excluded_branch(item.key)
        self._call_listeners(self.EVT_ITEM_UNASSIGNED, items)

    def _remove_excluded_branch(self, key):
        """Remove an excluded branch and unused hierarchy-only ancestors."""
        descendants = list(self._iter_tree_items(self.excluded, key))
        branch_keys = [key] + descendants
        parent = self.excluded.parent(key)
        for branch_key in branch_keys:
            self._excluded_keys.discard(int(branch_key))
        self.excluded.delete(key)

        while parent:
            try:
                parent_key = int(parent)
            except (TypeError, ValueError):
                break
            if parent_key in self._excluded_keys:
                break
            if self.excluded.get_children(parent):
                break
            next_parent = self.excluded.parent(parent)
            self.excluded.delete(parent)
            parent = next_parent

    def init_trees(self, all_entities, right_entities, excluded_entities=None,
                   selected_entities=None):
        """Write given entities into left tree."""
        self.clear()
        left_entities = all_entities
        self._selected_entities = selected_entities or []
        self._selected_keys = {entity.key for entity in self._selected_entities}
        self._excluded_entities = excluded_entities or []
        self._excluded_keys = {entity.key for entity in self._excluded_entities}
        for entity in left_entities:
            self.left.add_item(entity)
        for entity in right_entities:
            self.right.add_item(entity)
        if self.allow_exclude:
            for entity in self._excluded_entities:
                self.excluded.add_item(entity)
        self._update_toggle_button(self.left, self.left_toggle_button)
        self._update_toggle_button(self.right, self.right_toggle_button)
        if self.allow_exclude:
            self._update_toggle_button(self.excluded,
                                       self.excluded_toggle_button)

    def clear(self):
        """Clear selector."""
        self._selected_keys.clear()
        self._excluded_keys.clear()
        self.left.clear()
        self.right.clear()
        if self.allow_exclude:
            self.excluded.clear()
        self._update_toggle_button(self.left, self.left_toggle_button)
        self._update_toggle_button(self.right, self.right_toggle_button)
        if self.allow_exclude:
            self._update_toggle_button(self.excluded,
                                       self.excluded_toggle_button)

    def selected_items(self):
        """Return the selected items."""
        raise NotImplementedError

    def excluded_items(self):
        """Return items currently in the excluded tree."""
        raise NotImplementedError

    def excluded_keys(self):
        """Return the explicitly excluded entity keys."""
        return set(self._excluded_keys)

    def selected_keys(self):
        """Return the explicitly included entity keys."""
        return set(self._selected_keys)

    def load_items(self, items):
        """Load initial items into tree views.

        :param items: entities to display in right tree.
        :type items: [Entity]
        """
        raise NotImplementedError
