# coding=utf-8
"""
The UI for master data management of groups and tags.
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
import time
import tkinter as tk
from tkinter import messagebox
from tkinter import ttk

from .uicommon import Observable


class PicTreeView(ttk.Treeview, Observable):
    """Extended tree view."""

    @staticmethod
    def _position_dialog_near_mouse(dialog, widget=None):
        """Position a dialog near the mouse pointer.

        Falls back to centering on screen/parent if mouse coordinates cannot
        be determined or dialog would be positioned off-screen.

        :param dialog: dialog to position.
        :type dialog: tk.Toplevel
        :param widget: reference widget to query pointer coordinates from.
        :type widget: tk.Misc
        """
        dialog.update_idletasks()
        dialog_w = dialog.winfo_reqwidth()
        dialog_h = dialog.winfo_reqheight()
        ref = widget or dialog
        try:
            pointer_x = ref.winfo_pointerx()
            pointer_y = ref.winfo_pointery()
        except (AttributeError, tk.TclError):
            pointer_x = ref.winfo_rootx() + ref.winfo_width() // 2
            pointer_y = ref.winfo_rooty() + ref.winfo_height() // 2

        # Offset slightly so cursor is inside/near top-left but visible
        x = pointer_x - 50
        y = pointer_y - 30

        # Keep dialog within screen bounds
        screen_w = dialog.winfo_screenwidth()
        screen_h = dialog.winfo_screenheight()
        x = max(10, min(x, screen_w - dialog_w - 10))
        y = max(10, min(y, screen_h - dialog_h - 10))
        dialog.geometry('+{}+{}'.format(x, y))

    @staticmethod
    def _center_dialog(dialog, parent):
        """Center a dialog over the parent widget or window.

        :param dialog: dialog to center.
        :type dialog: tk.Toplevel
        :param parent: parent widget relative to which the dialog is centered.
        :type parent: tk.Misc
        """
        parent.update_idletasks()
        dialog.update_idletasks()
        parent_x = parent.winfo_rootx()
        parent_y = parent.winfo_rooty()
        parent_w = parent.winfo_width()
        parent_h = parent.winfo_height()
        dialog_w = dialog.winfo_reqwidth()
        dialog_h = dialog.winfo_reqheight()
        x = parent_x + (parent_w - dialog_w) // 2
        y = parent_y + (parent_h - dialog_h) // 2
        dialog.geometry('+{}+{}'.format(x, y))

    def __init__(self, master, **kwargs):
        super().__init__(master, **kwargs)
        self.EVT_ITEM_DELETED = '<<ItemDeleted>>'
        Observable.__init__(self, super().bind, {self.EVT_ITEM_DELETED})
        self.logger = logging.getLogger('picdb.ui')
        self.allow_file_delete = False
        self.menu = tk.Menu(self)
        self.menu.add_command(label='Delete selected items',
                              command=self.__delete_selected_items)
        self.bind('<2>', self._show_context_menu)
        self.bind('<3>', self._show_context_menu)
        self.bind('<Control-Button-1>', self._show_context_menu)

    def _show_context_menu(self, event):
        """Show the context menu at the pointer location."""
        self.menu.post(event.x_root, event.y_root)
        return 'break'

    @classmethod
    def create_instance(cls, master, **kwargs):
        """Factory method."""
        return PicTreeView(master, **kwargs)

    def clear(self):
        """Remove all items from tree."""
        items = self.get_children()
        if items:
            self.delete(*items)
        if hasattr(self, '_lazy_loaded_nodes'):
            self._lazy_loaded_nodes.clear()

    def add_item(self, item, sort=True):
        """Add given item to tree.

        Keeps tree sorted by item names.

        :param item: item to add
        :type item: Entity
        """
        children = self.get_children(item=None)
        index = 'end'
        if sort:
            for idx, child in enumerate(children):
                if self._is_less(item, child):
                    index = idx
                    break
        try:
            self.insert('', index, item.key,
                        text=item.name, values=self._additional_values(item))
        except tk.TclError as exc:
            msg = 'Error when adding item [{0}] with name {1}. '\
                  'Exception was: {2}.'.format(item.key, item.name, exc)
            self.logger.error(msg)

    def bind(self, sequence=None, func=None, add=None):
        """Bind to this widget at event SEQUENCE a call to function FUNC."""
        Observable.bind(self, sequence, func, add)

    def _is_less(self, item, key):
        """Is given item less than item by key?

        :param item: item to compare.
        :type item: Entity
        :param key: item identifier in tree.
        :type key: str
        :return: True if item is less
        :rtype: bool
        """
        raise NotImplementedError

    def _additional_values(self, item):
        """Provide a tuple with values to display in the tree."""
        raise NotImplementedError

    def selected_items(self):
        """Provide list of items selected in tree.

        :return: selected items
        :rtype: [Entity]
        """
        raise NotImplementedError

    def __delete_selected_items(self):
        """Delete selected items."""
        items = self.selected_items()
        proceed, delete_file = self._confirm_delete(items)
        if proceed:
            self.logger.info(
                'Delete item command triggered on: %s', str(items))
            self._delete_items(items, delete_file=delete_file)
            for item in items:
                self.delete(item.key)
            self._call_listeners(self.EVT_ITEM_DELETED, None)

    def _confirm_delete(self, items):
        """Ask whether the selected items should be deleted.

        Returns (proceed, delete_file_from_filesystem), where
        delete_file_from_filesystem is only meaningful for picture trees.
        """
        parent = self.winfo_toplevel()
        dialog = tk.Toplevel(parent)
        dialog.title('Delete items?')
        dialog.transient(parent)
        dialog.grab_set()
        dialog.resizable(False, False)

        result = {'proceed': False, 'delete_file': False}

        def cancel():
            dialog.destroy()

        if not self.allow_file_delete:
            dialog.rowconfigure(0, weight=1)
            dialog.columnconfigure(0, weight=1)
            dialog.columnconfigure(1, weight=1)

            tk.Label(dialog,
                     text='Do you want to delete the selected items from '
                          'database?\nNothing will be deleted from the file '
                          'system.',
                     justify=tk.LEFT).grid(row=0, column=0,
                                           columnspan=2,
                                           padx=12,
                                           pady=(12, 8),
                                           sticky=tk.W)

            def delete_simple():
                result['proceed'] = True
                dialog.destroy()

            ttk.Button(dialog, text='Delete', command=delete_simple)\
                .grid(row=1, column=0, padx=(12, 4), pady=(0, 10), sticky=tk.E)
            ttk.Button(dialog, text='Cancel', command=cancel)\
                .grid(row=1, column=1, padx=(4, 12), pady=(0, 10), sticky=tk.W)

            dialog.update_idletasks()
            self._position_dialog_near_mouse(dialog, self)
            dialog.wait_window(dialog)
            return result['proceed'], False

        dialog.rowconfigure(0, weight=1)
        dialog.columnconfigure(0, weight=1)

        tk.Label(dialog,
                 text='Do you want to delete the selected items from '
                      'database?').grid(row=0, column=0,
                                        columnspan=2,
                                        padx=10,
                                        pady=(10, 5),
                                        sticky=tk.W)
        delete_file_var = tk.BooleanVar(dialog, value=False)
        ttk.Checkbutton(dialog,
                        text='Delete image file also',
                        variable=delete_file_var,
                        offvalue=False,
                        onvalue=True).grid(row=1, column=0,
                                            columnspan=2,
                                            padx=10,
                                            pady=(0, 10),
                                            sticky=tk.W)

        def confirm_file_deletion():
            sub_dialog = tk.Toplevel(dialog)
            sub_dialog.title('Confirm file deletion')
            sub_dialog.transient(dialog)
            sub_dialog.grab_set()
            sub_dialog.resizable(False, False)
            sub_dialog.rowconfigure(0, weight=1)
            sub_dialog.columnconfigure(0, weight=1)
            sub_dialog.columnconfigure(1, weight=1)

            tk.Label(sub_dialog,
                     text='This will permanently delete the selected '
                          'image file from the file system.\nContinue?',
                     justify=tk.LEFT).grid(row=0, column=0,
                                           columnspan=2,
                                           padx=12,
                                           pady=(12, 8),
                                           sticky=tk.W)

            sub_result = {'confirmed': False}

            def sub_ok():
                sub_result['confirmed'] = True
                sub_dialog.destroy()

            def sub_cancel():
                sub_dialog.destroy()

            ttk.Button(sub_dialog, text='Delete file', command=sub_ok)\
                .grid(row=1, column=0, padx=(12, 4), pady=(0, 10), sticky=tk.E)
            ttk.Button(sub_dialog, text='Cancel', command=sub_cancel)\
                .grid(row=1, column=1, padx=(4, 12), pady=(0, 10), sticky=tk.W)

            sub_dialog.update_idletasks()
            self._position_dialog_near_mouse(sub_dialog, dialog)
            sub_dialog.wait_window(sub_dialog)
            return sub_result['confirmed']

        def delete_selected():
            file_delete = delete_file_var.get()
            if file_delete:
                if not confirm_file_deletion():
                    return
                result['delete_file'] = True
            else:
                result['delete_file'] = False
            result['proceed'] = True
            dialog.destroy()

        ttk.Button(dialog, text='Delete', command=delete_selected)\
            .grid(row=2, column=0, padx=(10, 5), pady=(0, 10), sticky=tk.E)
        ttk.Button(dialog, text='Cancel', command=cancel)\
            .grid(row=2, column=1, padx=(5, 10), pady=(0, 10), sticky=tk.W)

        dialog.update_idletasks()
        self._position_dialog_near_mouse(dialog, self)

        dialog.wait_window(dialog)
        if not result['proceed']:
            return False, False
        return True, result['delete_file']

    def _delete_items(self, items, delete_file=False):
        """Delete given items.

        :param items: items to delete.
        :type items: [Entity]
        :param delete_file: also remove files from the file system.
        :type delete_file: bool
        """
        raise NotImplementedError


class HierarchicalTreeView(PicTreeView):
    """Tree view supporting hierarchical items."""

    def __init__(self, master, open_items=False, allow_change_parent=False,
                 **kwargs):
        """Initialize tree view.

        :param master: widget's master
        :type master: tk.Widget
        :param open_items: always open hierarchical items.
        :type open_items: bool
        :param allow_change_parent: allow changing an item's parent.
        :type allow_change_parent: bool
        """
        super().__init__(master, **kwargs)
        self.open_items = open_items
        self._allow_change_parent = allow_change_parent
        self._dnd_active = False
        self._dnd_start_item = None
        self._dnd_last_hovered_item = None
        self._dnd_last_hovered_time = None
        self._lazy_loaded_nodes = set()
        self._lazy_child_loader = None
        self.bind('<<TreeviewOpen>>', self._on_tree_node_open)
        if self._allow_change_parent:
            self.bind('<Button-1>', self._dnd_start)
            self.bind('<ButtonRelease-1>', self._dnd_finish)
            self.menu.add_command(label='Unlink from parent',
                                  command=self._unlink_from_parent)

    def _collapse_descendants(self, parent):
        """Recursively fold all descendant nodes under the given parent."""
        for child in self.get_children(parent):
            self.item(child, open=False)
            self._collapse_descendants(child)

    def _on_tree_node_open(self, event=None):
        """Hydrate child rows only when the user opens a tree node.

        Prefer the tree's own focus item, then fall back to the event widget's
        focus so the loader sees the branch the user is expanding.
        """
        node = self.focus()
        if event is not None and hasattr(event, 'widget'):
            try:
                opened_node = event.widget.focus()
            except (AttributeError, TclError):
                opened_node = None
            if opened_node:
                node = opened_node
        if not node:
            return
        self._collapse_descendants(node)
        if node in self._lazy_loaded_nodes:
            return
        if self._lazy_child_loader is None:
            return
        self._lazy_loaded_nodes.add(node)
        self._load_children_for_node(node)

    def _load_children_for_node(self, node):
        """Fill a branch on demand for the given parent node key.

        Subclasses can install a callback in ``self._lazy_child_loader`` and
        return an entity list; the base tree will insert those items using the
        standard hierarchical item insertion path.
        """
        if self._lazy_child_loader is None:
            return
        children = self._lazy_child_loader(node)
        if not children:
            return
        for child in children:
            if not self.exists(child.key):
                self.add_item(child)

    def _dnd_start(self, event):
        """Start possible dnd action."""
        item = self.identify_row(event.y)
        self._dnd_start_item = item
        self.bind('<Motion>', self._dnd_motion)

    def _dnd_finish(self, event):
        """Finish dnd action."""
        item = self.identify_row(event.y)
        try:
            if item != self._dnd_start_item and self._confirm_dnd_action(
                    self._dnd_start_item, item):
                self.logger.info('Finish DND on item %d', str(item))
                self._dnd_action(self._dnd_start_item, item)
        finally:
            self.config(cursor='')
            self._dnd_start_item = None
            self._dnd_active = False
            self.unbind('<Motion>')

    def _confirm_dnd_action(self, start_item, target_item):
        """Ask the user to confirm a drag 'n' drop re-parenting.

        Drag 'n' drop can be triggered unintentionally, so require an
        explicit confirmation before the item's parent is actually changed.

        :param start_item: item which was dragged
        :type start_item: str
        :param target_item: item it was dropped on
        :type target_item: str
        :return: True if the user confirmed the move
        :rtype: bool
        """
        start_label = self.item(start_item, 'text') if start_item else start_item
        target_label = self.item(target_item, 'text') if target_item \
            else 'top level'

        parent = self.winfo_toplevel()
        dialog = tk.Toplevel(parent)
        dialog.title('Confirm move')
        dialog.transient(parent)
        dialog.grab_set()
        dialog.resizable(False, False)
        dialog.rowconfigure(0, weight=1)
        dialog.columnconfigure(0, weight=1)
        dialog.columnconfigure(1, weight=1)

        tk.Label(dialog,
                 text="Move '{}' under '{}'?".format(start_label, target_label),
                 justify=tk.LEFT).grid(row=0, column=0,
                                       columnspan=2,
                                       padx=12,
                                       pady=(12, 8),
                                       sticky=tk.W)

        result = {'confirmed': False}

        def confirm_move():
            result['confirmed'] = True
            dialog.destroy()

        def cancel_move():
            dialog.destroy()

        ttk.Button(dialog, text='Move', command=confirm_move)\
            .grid(row=1, column=0, padx=(12, 4), pady=(0, 10), sticky=tk.E)
        ttk.Button(dialog, text='Cancel', command=cancel_move)\
            .grid(row=1, column=1, padx=(4, 12), pady=(0, 10), sticky=tk.W)

        dialog.update_idletasks()
        self._position_dialog_near_mouse(dialog, self)
        dialog.wait_window(dialog)
        return result['confirmed']

    def _dnd_action(self, start_item, target_item):
        """Item start was dragged to item target.

        Override this method to implement the desired action.

        :param start_item: item which is dragged
        :type start_item: str
        :param target_item: item to drop on
        :type target_item: str
        """
        self.logger.info('Item %s was dragged to %s', str(start_item),
                         str(target_item))

    def _dnd_motion(self, event):
        """Start dnd action."""
        if not self._dnd_active:
            self._dnd_active = True
            self.config(cursor='exchange')
        item = self.identify_row(event.y)
        if item == self._dnd_last_hovered_item:
            # open item only if we waited long enough: #61
            if time.time() - self._dnd_last_hovered_time > 0.5:
                self.item(item, open=True)
        else:
            # remember item and time
            self._dnd_last_hovered_item = item
            self._dnd_last_hovered_time = time.time()

    def add_item(self, item):
        """Add given item to tree.

        Keeps tree sorted by item names.

        The lazy child loader is intentionally not called here. Branches must
        hydrate only when the user opens a node, so the selector right-hand
        tree remains locked to the selected ancestor chain/subtree instead of
        turning into a full materialized hierarchy while items are inserted.

        :param item: item to add
        :type item: Entity
        """
        parent_key = ''
        if item.parent is not None:
            if not self.exists(item.parent.key):
                self.add_item(item.parent)
            parent_key = str(item.parent.key)
        index = self._determine_index_for_insert(item)
        if not self.exists(item.key):
            self.insert(parent_key, index, item.key,
                        text=item.name, values=self._additional_values(item))
            if self.open_items:
                self.item(item.key, open=True)

    def _determine_index_for_insert(self, item):
        """Determine the index in parents children list to insert the given
        item.

        :param item: item to insert
        :type item: Entity
        :return: index to insert item
        :rtype: str
        """
        children = self.get_children(
            item=item.parent.key if item.parent is not None else None)
        index = 'end'
        for idx, child in enumerate(children):
            if self._is_less(item, child):
                index = idx
                break
        return index

    def get_all_items(self):
        """Provide all items currently in the tree.

        :return: list of all items (keys) in the tree.
        :rtype: [int]
        """
        all_items = []
        items = list(self.get_children())
        while items:
            item = items.pop()
            all_items.append(int(item))
            items.extend(self.get_children(item))
        return all_items

    def _unlink_from_parent(self):
        """Unlink item from parent."""
        raise NotImplementedError

    def _is_less(self, item, key):
        """Is given item less than item by key?

        :param item: item to compare.
        :type item: Entity
        :param key: item identifier in tree.
        :type key: str
        :return: True if item is less
        :rtype: bool
        """
        raise NotImplementedError

    def _additional_values(self, item):
        """Provide a tuple with values to display in the tree."""
        raise NotImplementedError

    def selected_items(self):
        """Provide list of items selected in tree.

        :return: selected items
        :rtype: [Entity]
        """
        raise NotImplementedError

    def _delete_items(self, items):
        """Delete given items.

        :param items: items to delete.
        :type items: [Entity]
        """
        raise NotImplementedError


class FilteredTreeView(ttk.Frame, Observable):
    """Abstract filter_tree class."""

    def __init__(self, master, tree_factory, **kwargs):
        super().__init__(master, **kwargs)
        self.logger = logging.getLogger('picdb.ui')
        self.EVT_ITEM_SELECTED = '<<ItemSelected>>'
        self.EVT_ITEM_DELETED = '<<ItemDeleted>>'
        Observable.__init__(self, super().bind,
                            {self.EVT_ITEM_SELECTED, self.EVT_ITEM_DELETED})
        self.filter_frame = None
        self.tree = None
        self.tree_factory = tree_factory
        self.limit_default = 500
        self.limit_entry = None
        self._create_widgets()
        self.tree.bind('<<TreeviewSelect>>', self._item_selected)
        self.tree.bind(self.tree.EVT_ITEM_DELETED, self._item_deleted)

    def _update_toggle_button(self, tree, button):
        """Synchronize a toggling button label with the tree state."""
        if button is None:
            return
        button.configure(text='fold' if self._tree_has_open_items(tree)
                         else 'unfold')

    def _toggle_tree_state(self, tree, button):
        """Flip a tree between a fully folded and unfolded state."""
        if tree is None:
            return
        should_open = not self._tree_has_open_items(tree)
        self._set_tree_state(tree, should_open)
        self._update_toggle_button(tree, button)

    def _iter_tree_items(self, tree, parent=None):
        """Iterate through the complete hierarchical tree.

        This is used by the fold/unfold helpers in filtered master-data trees.
        """
        if tree is None:
            return
        for item in tree.get_children(parent):
            yield item
            for child in self._iter_tree_items(tree, item):
                yield child

    def _tree_has_open_items(self, tree):
        """Return True if the tree has any branch open."""
        if tree is None:
            return False
        for item in self._iter_tree_items(tree):
            if tree.item(item, 'open'):
                return True
        return False

    def _set_tree_state(self, tree, open_state):
        """Force all visible tree nodes to the requested fold/unfold state."""
        if tree is None:
            return
        for item in self._iter_tree_items(tree):
            tree.item(item, open=open_state)

    def _toggle_tree_for_filtered_view(self, open_state):
        """Expose a generic fold/unfold operation for the filtered tree."""
        if self.tree is None:
            return
        self._set_tree_state(self.tree, open_state)
        if hasattr(self, 'toggle_button'):
            self._update_toggle_button(self.tree, self.toggle_button)

    def _create_widgets(self):
        self.rowconfigure(0, weight=0)
        self.rowconfigure(1, weight=1)
        self.columnconfigure(0, weight=1)
        self._create_filter_frame()
        self.filter_frame.grid(row=0, column=0,
                               sticky=(tk.W, tk.N, tk.E, tk.S))
        self.tree = self.tree_factory(self)
        self.tree._lazy_child_loader = None
        self.tree.grid(row=1, column=0,
                       sticky=(tk.W, tk.N, tk.E, tk.S))

    def _create_filter_frame(self):
        """Provide a frame for selection of filter criteria."""
        raise NotImplementedError('Please override this method.')

    def selected_items(self):
        """Provide list of items selected in tree.

        :return: selected items
        :rtype: list(Entity)
        """
        raise NotImplementedError('Please override this method.')

    def add_item_to_tree(self, item, sort=True):
        """Add given item to tree view.

        :param item: item to add.
        :type item: Entity
        """
        self.tree.add_item(item, sort=sort)

    def bind(self, sequence=None, func=None, add=None):
        """Bind to this widget at event SEQUENCE a call to function FUNC."""
        Observable.bind(self, sequence, func, add)

    def load_items(self):
        """Load a bunch of items from database."""
        self.tree.clear()
        items = self._retrieve_items()
        # reverse sort items to speed up insertion into tree
        for item in reversed(sorted(items)):
            self.tree.add_item(item)
        if hasattr(self, 'toggle_button'):
            self._update_toggle_button(self.tree, self.toggle_button)

    def _retrieve_items(self):
        """Retrieve items to load into tree view.

        :return: select items
        :rtype: list[Entity]
        """
        raise NotImplementedError('Please override this method.')

    def _item_selected(self, event):
        """An item in the tree view was selected."""
        items = self.tree.selection()
        if items:
            self._call_listeners(self.EVT_ITEM_SELECTED, event)

    def _item_deleted(self, event):
        """A tree item was deleted. Call listeners."""
        self._call_listeners(self.EVT_ITEM_DELETED, event)

    def _validate_limit(self):
        """Validator for limit entry."""
        limit = self.limit_entry.get()
        self.logger.info("limit = %s", str(limit))
        try:
            int(limit)
        except ValueError:
            self.limit_entry.delete(0, len(limit))
            self.limit_entry.insert(0, str(self.limit_default))
        return True
