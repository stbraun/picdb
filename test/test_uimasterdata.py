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
