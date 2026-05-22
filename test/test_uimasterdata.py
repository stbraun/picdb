# coding=utf-8
"""Test context menu support for UI tree views."""

import tkinter as tk

from picdb.uimasterdata import PicTreeView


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
