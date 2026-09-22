# coding=utf-8
"""
Manage pictures via UI.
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
import os
import queue
import subprocess
import threading
import tkinter as tk
from tkinter import filedialog, messagebox, ttk, TclError
import webbrowser
from io import BytesIO
from urllib.parse import urlparse, unquote

from PIL import Image, ImageCms, ImageOps, ImageTk

try:
    RESAMPLING_FILTER = Image.Resampling.LANCZOS
except AttributeError:
    RESAMPLING_FILTER = Image.ANTIALIAS

try:
    # psd-tools renders PSD/PSB composites (incl. 16-bit) more reliably
    # than Pillow's built-in plugin. Optional: fall back to Pillow if absent.
    from psd_tools import PSDImage
except ImportError:
    PSDImage = None

from .commons import get_resource_path
from .groupservices import retrieve_groups_for_picture, save_group
from .persistence import DuplicateException, DBParameters, Persistence
from .picture import Picture
from .pictureservices import save_picture, retrieve_picture_by_path, \
    retrieve_filtered_pictures, retrieve_picture_by_key, delete_picture, \
    retrieve_missing_pictures, retrieve_duplicate_pictures, \
    retrieve_pictures_without_tags, retrieve_all_picture_paths, hash_picture
from .uicommon import tag_all_children, Observable
from .uigroups import GroupSelector
from .uimasterdata import PicTreeView, FilteredTreeView
from .uitags import TagSelector

# Extensions recognized as importable media files when scanning folders.
MEDIA_FILE_EXTENSIONS = {
    '.jpg', '.jpeg', '.png', '.gif', '.bmp', '.tif', '.tiff', '.webp',
    '.heic', '.heif', '.psd', '.psb', '.mp4', '.mov', '.mpg',
}



def _apply_color_profile(img):
    """Convert an image with an embedded ICC profile to sRGB.

    Tk's canvas is not color-managed and assumes sRGB, so images tagged with
    another profile (e.g. Adobe RGB, ProPhoto RGB) would otherwise render
    with incorrect, usually oversaturated, colors.

    :param img: image to convert.
    :type img: PIL.Image.Image
    :return: image converted to sRGB, or the original if it has no profile.
    :rtype: PIL.Image.Image
    """
    icc_bytes = img.info.get('icc_profile')
    if not icc_bytes:
        return img
    try:
        src_profile = ImageCms.ImageCmsProfile(BytesIO(icc_bytes))
        srgb_profile = ImageCms.createProfile('sRGB')
        mode = img.mode if img.mode in ('RGB', 'RGBA') else 'RGB'
        return ImageCms.profileToProfile(img, src_profile, srgb_profile,
                                         outputMode=mode)
    except ImageCms.PyCMSError:
        return img


def _open_image_for_display(path):
    """Open an image file for preview.

    Uses psd-tools to render PSD/PSB composites when available, and
    normalizes orientation according to any EXIF orientation tag.

    :param path: path to the image file.
    :type path: str
    :return: image ready for display.
    :rtype: PIL.Image.Image
    """
    ext = os.path.splitext(path)[1].lower()
    if ext in ('.psd', '.psb') and PSDImage is not None:
        img = PSDImage.open(path).composite()
    else:
        img = ImageOps.exif_transpose(Image.open(path))
    return _apply_color_profile(img)


def common_picture_tags(pictures):
    """Return tags that are common to all given pictures.

    The returned tags preserve the order of the first picture's tag list.

    :param pictures: pictures for which common tags shall be computed.
    :type pictures: [Picture]
    :return: list of tags that are assigned to every picture
    :rtype: [Tag]
    """
    if not pictures:
        return []
    first_picture_tags = list(pictures[0].tags)
    common_tags = [tag for tag in first_picture_tags
                   if all(tag in picture.tags for picture in pictures[1:])]
    return common_tags


def common_picture_groups(pictures):
    """Return groups assigned to every selected picture.

    The returned groups preserve the order of the first picture's group list.

    :param pictures: pictures for which common groups shall be computed.
    :type pictures: [Picture]
    :return: groups assigned to every picture
    :rtype: list[Group]
    """
    if not pictures:
        return []
    picture_groups = [retrieve_groups_for_picture(picture)
                      for picture in pictures]
    first_picture_groups = picture_groups[0]
    common_keys = {group.key for group in first_picture_groups}
    for groups in picture_groups[1:]:
        common_keys.intersection_update(group.key for group in groups)
    return [group for group in first_picture_groups
            if group.key in common_keys]


class PictureManagement(ttk.Frame):
    """Provides UI for importing pictures."""

    def __init__(self, master):
        super().__init__(master, borderwidth=2, relief=tk.GROOVE)
        self.logger = logging.getLogger('picdb.ui')
        self.logger.info("Creating Picture Management UI")
        self.content_frame = None
        self.control_frame = None
        self.filter_tree = None
        self.editor = None
        self.edit_button = None
        self.untagged_button = None
        self.tag_selector = None
        self.group_selector = None
        # canvas will hold the preview image.
        self.canvas = None
        # width and height will change when resizing the window.
        self._canvas_width = 800
        self._canvas_height = 1000
        # Currently edited picture
        self.current_picture = None
        # Currently displayed image. Only required to hold a reference to
        # the object.
        self.image = None
        # The tag assigned to the image currently displayed in canvas.
        self.image_tag = '__image__'
        self._create_widgets()
        # Bind listener for resize events to adapt image size for preview.
        self.canvas.bind("<Configure>", self._fit_image)
        # add key bindings: use self as (tk-)tag to bind a listener also to all
        # children widgets
        tag_all_children(self, self)
        self.bind('<Meta_L>r', self._reset)
        # bind listener for save event
        self.editor.bind(self.editor.EVT_ITEM_SAVED, self._refresh_saved_item)

    def _create_widgets(self):
        self.rowconfigure(0, weight=1)
        self.columnconfigure(0, weight=1)
        self._create_content_frame()
        self.content_frame.grid(row=0, column=0,
                                sticky=(tk.W, tk.N, tk.E, tk.S))
        self._create_control_frame()
        self.control_frame.grid(row=1, column=0,
                                sticky=(tk.W, tk.N, tk.E, tk.S))

    def _create_content_frame(self):
        self.content_frame = ttk.Frame(self)
        self.content_frame.grid_propagate(False)
        self.content_frame.rowconfigure(0, weight=1)
        self.content_frame.columnconfigure(0, weight=1)
        self.content_frame.columnconfigure(1, weight=0)
        self.content_frame.columnconfigure(2, weight=1)
        self.filter_tree = PictureFilteredTreeView(self.content_frame)
        self.filter_tree.grid(row=0, column=0,
                      sticky=(tk.W, tk.N, tk.E, tk.S))
        self.filter_tree.bind(self.filter_tree.EVT_ITEM_SELECTED,
                              self.item_selected)
        self.filter_tree.bind(self.filter_tree.EVT_ITEM_DELETED,
                              self._item_deleted)
        separator = self._create_grid_separator(
            self.content_frame, 1, self._resize_outer_panes)
        separator.bind('<ButtonRelease-1>', self._finish_outer_resize)
        separator.grid(row=0, column=1, sticky=(tk.N, tk.S))
        self.right_pane = ttk.Frame(self.content_frame)
        self.right_pane.grid(row=0, column=2,
                             sticky=(tk.W, tk.N, tk.E, tk.S))
        self.right_pane.grid_propagate(False)
        self.right_pane.rowconfigure(0, weight=1)
        self.right_pane.columnconfigure(0, weight=1)
        self.right_pane.columnconfigure(1, weight=0)
        self.right_pane.columnconfigure(2, weight=4)
        self.right_pane.columnconfigure(0, minsize=160)
        self.right_pane.columnconfigure(2, minsize=160)
        self.editor = PictureMetadataEditor(self.right_pane)
        self.editor.grid_propagate(False)
        self.editor.grid(row=0, column=0,
                         sticky=(tk.W, tk.N, tk.E, tk.S))
        separator = self._create_grid_separator(
            self.right_pane, 1, self._resize_right_panes)
        separator.bind('<ButtonRelease-1>', self._finish_right_resize)
        separator.grid(row=0, column=1, sticky=(tk.N, tk.S))
        self.canvas = tk.Canvas(self.right_pane, width=1, height=1)
        self.canvas.grid(row=0, column=2, sticky=(tk.W, tk.N, tk.E, tk.S))

    @staticmethod
    def _create_grid_separator(parent, column, callback):
        separator = tk.Frame(parent, width=6, cursor='sb_h_double_arrow',
                             background='#5f5f5f')
        separator.bind('<Button-1>', callback)
        separator.bind('<B1-Motion>', callback)
        return separator

    def _resize_outer_panes(self, event):
        total_width = self.content_frame.winfo_width()
        if total_width <= 0:
            return
        pointer_x = event.x_root - self.content_frame.winfo_rootx()
        if not getattr(self, '_outer_resize_state', None):
            event.widget.grab_set()
            self._outer_resize_state = (pointer_x,
                                        self.filter_tree.winfo_width(),
                                        self.right_pane.winfo_width())
        start_x, left_start, right_start = \
            self._outer_resize_state
        delta = pointer_x - start_x
        left_minimum = 360
        right_minimum = 326
        available_width = max(left_minimum + right_minimum, total_width - 6)
        if total_width - 6 < left_minimum + right_minimum:
            return
        left_width = min(max(left_minimum, left_start + delta),
                 available_width - right_minimum)
        right_width = available_width - left_width
        self.content_frame.columnconfigure(0, minsize=int(left_width), weight=0)
        self.content_frame.columnconfigure(2, minsize=int(right_width), weight=0)
        self.filter_tree.configure(width=int(left_width))
        self.right_pane.configure(width=int(right_width))

    def _finish_outer_resize(self, _event=None):
        self._outer_resize_state = None
        if _event is not None:
            _event.widget.grab_release()

    def _resize_right_panes(self, event):
        total_width = self.right_pane.winfo_width()
        if total_width <= 0:
            return
        pointer_x = event.x_root - self.right_pane.winfo_rootx()
        if not getattr(self, '_right_resize_state', None):
            event.widget.grab_set()
            self._right_resize_state = (pointer_x, self.editor.winfo_width(),
                                        self.canvas.winfo_width())
        start_x, editor_start, viewer_start = self._right_resize_state
        viewer_width = max(160, viewer_start - (pointer_x - start_x))
        editor_width = max(160, total_width - viewer_width - 6)
        self.right_pane.columnconfigure(0, minsize=int(editor_width), weight=0)
        self.right_pane.columnconfigure(2, minsize=int(viewer_width), weight=0)

    def _finish_right_resize(self, event=None):
        self._right_resize_state = None
        if event is not None:
            event.widget.grab_release()

    def _create_control_frame(self):
        self.control_frame = ttk.Frame(self, borderwidth=2, relief=tk.GROOVE)
        self.columnconfigure(0, weight=1)
        load_button = ttk.Button(self.control_frame, text='load pictures',
                                 command=self.load_pictures)
        load_button.grid(row=0, column=0, sticky=(tk.W, tk.N))
        add_button = ttk.Button(self.control_frame, text='add picture',
                                command=self.add_picture)
        add_button.grid(row=0, column=1, sticky=(tk.W, tk.N))
        import_button = ttk.Button(self.control_frame, text='import pictures',
                                   command=self.import_pictures)
        import_button.grid(row=0, column=2, sticky=(tk.W, tk.N))
        missing_button = ttk.Button(self.control_frame,
                                    text='find missing pictures',
                                    command=self.find_missing_pictures)
        missing_button.grid(row=0, column=3, sticky=(tk.W, tk.N))
        new_button = ttk.Button(self.control_frame,
                                text='find new pictures',
                                command=self.find_new_pictures)
        new_button.grid(row=0, column=4, sticky=(tk.W, tk.N))
        duplicate_button = ttk.Button(
            self.control_frame, text='find duplicate pictures',
            command=self.find_duplicate_pictures)
        duplicate_button.grid(row=0, column=5, sticky=(tk.W, tk.N))
        self.untagged_button = ttk.Button(
            self.control_frame, text='find pictures without tags',
            command=self.find_pictures_without_tags)
        self.untagged_button.grid(row=0, column=6, sticky=(tk.W, tk.N))
        rst_text = 'reset selection [CMD-R]'
        clear_button = ttk.Button(self.control_frame, text=rst_text,
                                  command=self._reset)
        clear_button.grid(row=0, column=7, sticky=(tk.W, tk.N))

    def load_pictures(self):
        """Load a bunch of pictures from database."""
        self.clear()
        self.filter_tree.tree.sort_by_hash = False
        self.filter_tree.load_items()

    def add_picture(self):
        """Push empty picture to editor."""
        self.clear()
        item_ = Picture(None, '', '', '')
        self.editor.load_picture(item_)

    def import_pictures(self):
        """Let user select pictures and import them into database."""
        files = filedialog.askopenfilenames()
        self.logger.info('Files selected for import: %s', str(files))
        pictures = []
        for path in files:
            picture = Picture(None, os.path.basename(path), path, "",
                              hash_value=hash_picture(path))
            pictures.append(picture)
        import_counter = 0
        duplicate_counter = 0
        for pic in pictures:
            try:
                save_picture(pic)
            except DuplicateException:
                duplicate_counter += 1
                self.logger.warning(
                    'Duplicate picture not imported: %s', str(pic))
            else:
                # save_picture() already populated pic.key via RETURNING id,
                # so re-fetching the same row from the database is redundant.
                self.filter_tree.add_item_to_tree(pic)
                import_counter += 1
        msg_tmpl = '{} pictures added.\n{} duplicates.'
        messagebox.showinfo(title='Picture Import',
                            message=msg_tmpl.format(
                                import_counter if import_counter > 0 else 'No',
                                duplicate_counter if duplicate_counter > 0
                                else 'No'))

    def find_missing_pictures(self):
        """Show and select all pictures whose files are no longer present."""
        self.logger.info('Checking pictures for missing files')
        missing = retrieve_missing_pictures()
        if not missing:
            messagebox.showinfo(title='Missing pictures',
                                message='No missing pictures found.')
            return
        self.filter_tree.tree.clear()
        for pic in missing:
            self.filter_tree.add_item_to_tree(pic)
        item_ids = [str(pic.key) for pic in missing]
        self.filter_tree.tree.selection_set(item_ids)
        self.item_selected(None)
        messagebox.showinfo(title='Missing pictures',
                            message='{} pictures with missing files were '
                                    'selected for review.'.format(len(missing)))

    def find_new_pictures(self):
        """Search a folder for media files not yet registered and import
        them.

        The number of imports is capped by the "Max. number of records"
        filter field.
        """
        folder = filedialog.askdirectory(title='Select folder to search')
        if not folder:
            return
        recursive = messagebox.askyesno(
            title='Search mode',
            message='Search subfolders recursively?')
        limit = self.filter_tree.limit_var.get()
        self.logger.info(
            'Searching for new pictures in %s (recursive=%s, limit=%s)',
            folder, recursive, limit)
        existing_paths = retrieve_all_picture_paths()
        new_paths = self._scan_folder_for_new_media(
            folder, recursive, existing_paths, limit)
        if not new_paths:
            messagebox.showinfo(title='Find new pictures',
                                message='No new pictures found.')
            return
        import_counter = 0
        duplicate_counter = 0
        for path in new_paths:
            picture = Picture(None, os.path.basename(path), path, "",
                              hash_value=hash_picture(path))
            try:
                save_picture(picture)
            except DuplicateException:
                duplicate_counter += 1
                self.logger.warning(
                    'Duplicate picture not imported: %s', str(picture))
            else:
                self.filter_tree.add_item_to_tree(picture)
                import_counter += 1
        msg_tmpl = '{} new pictures imported.\n{} duplicates skipped.'
        message = msg_tmpl.format(
            import_counter if import_counter > 0 else 'No',
            duplicate_counter if duplicate_counter > 0 else 'No')
        if len(new_paths) >= limit:
            message += '\nLimit of {} reached; more files may exist.'.format(
                limit)
        messagebox.showinfo(title='Find new pictures', message=message)

    @staticmethod
    def _scan_folder_for_new_media(folder, recursive, existing_paths, limit):
        """Return up to limit file paths under folder not yet registered.

        :param folder: folder to search.
        :type folder: str
        :param recursive: search subfolders too if True.
        :type recursive: bool
        :param existing_paths: paths already registered in the database.
        :type existing_paths: set[str]
        :param limit: maximum number of paths to return.
        :type limit: int
        :return: paths of media files not in existing_paths.
        :rtype: [str]
        """
        new_paths = []
        if limit <= 0:
            return new_paths
        if recursive:
            for root, _dirs, files in os.walk(folder):
                for name in sorted(files):
                    if os.path.splitext(name)[1].lower() \
                            not in MEDIA_FILE_EXTENSIONS:
                        continue
                    path = os.path.join(root, name)
                    if path not in existing_paths:
                        new_paths.append(path)
                        if len(new_paths) >= limit:
                            return new_paths
        else:
            with os.scandir(folder) as entries:
                names = sorted(entry.name for entry in entries
                              if entry.is_file())
            for name in names:
                if os.path.splitext(name)[1].lower() \
                        not in MEDIA_FILE_EXTENSIONS:
                    continue
                path = os.path.join(folder, name)
                if path not in existing_paths:
                    new_paths.append(path)
                    if len(new_paths) >= limit:
                        return new_paths
        return new_paths

    def find_duplicate_pictures(self):
        """Show and select all pictures sharing a content hash."""
        self.logger.info('Checking pictures for duplicate hashes')
        duplicates = retrieve_duplicate_pictures()
        if not duplicates:
            messagebox.showinfo(title='Duplicate pictures',
                                message='No duplicate pictures found.')
            return
        self.filter_tree.tree.clear()
        self.filter_tree.tree.sort_by_hash = True
        for picture in duplicates:
            self.filter_tree.add_item_to_tree(picture)
        item_ids = [str(picture.key) for picture in duplicates]
        self.filter_tree.tree.selection_set(item_ids)
        self.item_selected(None)
        messagebox.showinfo(
            title='Duplicate pictures',
            message='{} pictures sharing hashes were selected for review.'.
            format(len(duplicates)))

    def find_pictures_without_tags(self):
        """Show and select all pictures with no tag assignments."""
        self.logger.info('Checking pictures for tagless images')
        proceed = messagebox.askyesno(
            title='Long-running search',
            message='Searching for pictures without tags may take several '
                    'minutes on large databases. Continue?')
        if not proceed:
            return

        limit = self.filter_tree.limit_var.get()
        untagged = retrieve_pictures_without_tags(limit)

        if not untagged:
            messagebox.showinfo(title='Pictures without tags',
                                message='No pictures without tags found.')
            return
        self.filter_tree.tree.clear()
        self.filter_tree.tree.sort_by_hash = False
        for picture in untagged:
            self.filter_tree.add_item_to_tree(picture)
        item_ids = [str(picture.key) for picture in untagged]
        self.filter_tree.tree.selection_set(item_ids)
        self.item_selected(None)
        messagebox.showinfo(
            title='Pictures without tags',
            message='{} pictures without tags were selected for review.'.
            format(len(untagged)))

    def item_selected(self, _):
        """An item in the tree view was selected."""
        pics = self.filter_tree.selected_items()
        if len(pics) == 1:
            self.current_picture = pics[0]
            self.editor.load_picture(self.current_picture)
            self._display_picture()
        else:
            self.clear()
            self.current_picture = None
            self.editor.load_picture_set(pics)

    def _item_deleted(self, _):
        """An item in the tree view was deleted."""
        self.clear()

    def _refresh_saved_item(self, _=None):
        """Item in editor was saved. Refresh tree view."""
        pic = self.editor.picture
        self.filter_tree.refresh_item_in_tree(pic)

    def _display_picture(self):
        """Display current picture in canvas."""
        if self.current_picture is not None:
            try:
                img = _open_image_for_display(self.current_picture.path)
            except FileNotFoundError:
                placeholder = get_resource_path('picdb',
                                                'resources/not_found.png')
                img = Image.open(placeholder)
            except (OSError, ValueError):
                placeholder = get_resource_path('picdb',
                                                'resources/not_supported.png')
                img = Image.open(placeholder)
            img.thumbnail(
                (self._canvas_width - 2, self._canvas_height - 2),
                RESAMPLING_FILTER)
            self.image = ImageTk.PhotoImage(img)
            self.canvas.delete(self.image_tag)  # delete old picture if any
            self.canvas.create_image(1, 1, anchor=tk.NW,
                                     state=tk.NORMAL,
                                     image=self.image,
                                     tags=self.image_tag)

    def _fit_image(self, event=None, _last=None):
        """Fit image inside application window on resize."""
        if _last is None:
            _last = [None, None]
        if event is not None and event.widget is self.canvas and (
                _last[0] != event.width or _last[1] != event.height):
            # size changed; update image
            self.logger.info(
                'Resize event on canvas: (%d, %d)', event.width, event.height)
            _last[:] = event.width, event.height
            self._canvas_width = event.width
            self._canvas_height = event.height
            self.after(1, self._display_picture)

    def _reset(self, _=None):
        """Reset all."""
        self.clear()
        self.filter_tree.clear_selection()
        return "break"

    def clear(self):
        """Clear editor and preview."""
        self.editor.clear()
        self.canvas.delete(self.image_tag)


class PictureFilteredTreeView(FilteredTreeView):
    """Provide a picture tree and a selection panel."""

    def __init__(self, master):
        self.logger = logging.getLogger('picdb.ui')
        self.path_filter_var = tk.StringVar()
        self.description_filter_var = tk.StringVar()
        self.limit_var = tk.IntVar()
        self.tag_selector = None
        self.group_selector = None
        self._selectors_loaded = False
        super().__init__(master, PictureReferenceTree.create_instance)
        self._set_default_filters()
        self.path_filter_entry = None
        self.description_filter_entry = None
        self.limit_var.set(self.limit_default)
        # Bind listener for visibility change of frame
        self.bind("<Visibility>", self._visibility_changed)

    def _create_widgets(self):
        self.rowconfigure(0, weight=1)
        self.columnconfigure(0, weight=1)
        self.rowconfigure(1, weight=1)
        self.rowconfigure(2, weight=1)
        self.columnconfigure(1, weight=0)
        self.columnconfigure(2, weight=1)
        self.filter_pane = ttk.Frame(self)
        self.filter_pane.grid(row=0, column=0, rowspan=3,
                              sticky=(tk.W, tk.N, tk.E, tk.S))
        self.filter_pane.grid_propagate(False)
        self.filter_pane.columnconfigure(0, weight=1)
        self.filter_pane.rowconfigure(0, weight=1)
        self.filter_pane.rowconfigure(1, weight=1)
        self.filter_pane.rowconfigure(2, weight=1)
        self._create_filter_frame(self.filter_pane)
        self.group_selector = GroupSelector(
            self.filter_pane,
            left_tree_options={'open_items': False},
            right_tree_options={'open_items': True},
            allow_exclude=True,
            text='Select group')
        self.group_selector.grid(row=1, column=0,
                                 sticky=(tk.N, tk.S, tk.W, tk.E))
        self.tag_selector = TagSelector(
            self.filter_pane,
            left_tree_options={'open_items': False},
            right_tree_options={'open_items': True},
            allow_exclude=True,
            text='Select tags')
        self.tag_selector.grid(row=2, column=0,
                               sticky=(tk.N, tk.S, tk.W, tk.E))
        self.filter_frame.grid(row=0, column=0,
                               sticky=(tk.W, tk.N, tk.E, tk.S))
        separator = tk.Frame(self, width=6, cursor='sb_h_double_arrow',
                             background='#5f5f5f')
        separator.grid(row=0, column=1, rowspan=3, sticky=(tk.N, tk.S))
        separator.bind('<Button-1>', self._resize_filter_panes)
        separator.bind('<B1-Motion>', self._resize_filter_panes)
        separator.bind('<ButtonRelease-1>', self._finish_filter_resize)
        self.tree_pane = ttk.Frame(self)
        self.tree_pane.grid(row=0, column=2, rowspan=3,
                    sticky=(tk.W, tk.N, tk.E, tk.S))
        self.tree_pane.grid_propagate(False)
        self.tree_pane.columnconfigure(0, weight=1)
        self.tree_pane.rowconfigure(0, weight=1)
        self.tree = self.tree_factory(self.tree_pane)
        self.grid_propagate(False)
        self.tree._lazy_child_loader = None
        self.tree.grid(row=0, column=0,
                       sticky=(tk.W, tk.N, tk.E, tk.S))

    def _resize_filter_panes(self, event):
        total_width = self.winfo_width()
        if total_width <= 0:
            return
        pointer_x = event.x_root - self.winfo_rootx()
        if not getattr(self, '_filter_resize_state', None):
            event.widget.grab_set()
            self._filter_resize_state = (pointer_x,
                                         self.filter_frame.winfo_width(),
                                         self.tree.winfo_width())
        start_x, filter_start, list_start = self._filter_resize_state
        available_width = max(360, total_width - 6)
        filter_width = min(max(180, filter_start + pointer_x - start_x),
                           available_width - 180)
        list_width = available_width - filter_width
        self.columnconfigure(0, minsize=int(filter_width), weight=0)
        self.columnconfigure(1, minsize=6, weight=0)
        self.columnconfigure(2, minsize=int(list_width), weight=0)

    def _finish_filter_resize(self, _event=None):
        self._filter_resize_state = None
        if _event is not None:
            _event.widget.grab_release()

    def _create_filter_frame(self, parent=None):
        self.filter_frame = ttk.Frame(parent or self)
        self.filter_frame.rowconfigure(0, weight=1)
        self.filter_frame.rowconfigure(1, weight=1)
        self.filter_frame.rowconfigure(2, weight=1)
        self.filter_frame.rowconfigure(3, weight=0)
        self.filter_frame.columnconfigure(0, weight=0)
        self.filter_frame.columnconfigure(1, weight=1)
        lbl_filter = ttk.Label(self.filter_frame, text='Filter on path')
        lbl_filter.grid(row=0, column=0, sticky=tk.E)
        self.path_filter_entry = ttk.Entry(self.filter_frame,
                                           textvariable=self.path_filter_var)
        self.path_filter_entry.grid(row=0, column=1, sticky=(tk.W, tk.E,))
        lbl_description_filter = ttk.Label(self.filter_frame,
                                           text='Filter on description')
        lbl_description_filter.grid(row=1, column=0, sticky=tk.E)
        self.description_filter_entry = ttk.Entry(
            self.filter_frame,
            textvariable=self.description_filter_var)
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
            self.filter_frame,
            text='unfold',
            command=lambda: self._toggle_tree_state(self.tree,
                                                     self.toggle_button))
        self.toggle_button.grid(row=3, column=1, sticky=(tk.W,), pady=(4, 0))

    def _set_default_filters(self):
        self.path_filter_var.set('%')
        self.description_filter_var.set('%')

    def selected_items(self):
        """Provide list of pictures selected in tree.

        :return: selected pictures
        :rtype: list(Picture)
        """
        return self.tree.selected_items()

    def _retrieve_items(self):
        """Retrieve a bunch of pictures from database.

        name_filter_var and limit_var are considered for retrieval.
        """
        path_filter = self.path_filter_var.get()
        description_filter = self.description_filter_var.get()
        limit = self.limit_var.get()
        groups = self.group_selector.selected_items()
        tags = self.tag_selector.selected_items()
        excluded_groups = self.group_selector.excluded_items()
        excluded_tags = self.tag_selector.excluded_items()
        pics = retrieve_filtered_pictures(path_filter, description_filter,
                          limit, groups, tags,
                          excluded_groups, excluded_tags)
        return pics

    def _visibility_changed(self, event):
        """Listener is called if visibility of widget changes.

        Defer selector item loading until the filter frame has been shown.
        """
        self.logger.info(
            'Visibility of PictureFilteredTreeView frame changed: %s',
            str(event.state))
        if not self._selectors_loaded:
            self._selectors_loaded = True
            self.tag_selector.load_items([])
            self.group_selector.load_items([])
            return
        self.tag_selector.load_items(self.tag_selector.selected_items(),
                                     self.tag_selector.excluded_items())
        self.group_selector.load_items(self.group_selector.selected_items(),
                                       self.group_selector.excluded_items())

    def clear_selection(self):
        """Clear current selection and reset filters to default."""
        self._set_default_filters()
        self.limit_var.set(self.limit_default)
        self.tag_selector.load_items([])
        self.group_selector.load_items([])
        self.tree.clear()

    def refresh_item_in_tree(self, pic):
        """Refresh representation of given picture in tree view."""
        self.tree.refresh_item(pic)


class PictureReferenceTree(PicTreeView):
    """A tree handling pictures."""

    def __init__(self, master, tree_only=False):
        self.tree_only = tree_only
        self.sort_by_hash = False
        columns = () if tree_only else ('path', 'description')
        super().__init__(master, columns=columns)
        self.allow_file_delete = True
        if not tree_only:
            self.heading('path', text='Path')
            self.heading('description', text='Description')
        self.column('#0', stretch=False)  # tree column shall not resize
        external_viewer_cmd = self._show_selected_pic_in_external_viewer
        self.menu.add_command(label='Show in external viewer',
                              command=external_viewer_cmd)
        self.menu.add_command(label='Reveal in Finder',
                              command=self._show_selected_pic_in_finder)
        self.menu.add_command(label='Recalculate hash',
                              command=self._recalculate_selected_pic_hash)

    @classmethod
    def create_instance(cls, master, tree_only=False):  # pylint: disable=W0221
        """Factory method."""
        return PictureReferenceTree(master, tree_only)

    def _additional_values(self, item):
        return () if self.tree_only else (item.path, item.description)

    def selected_items(self):
        """Provide list of pictures selected in tree.

        :return: selected pictures
        :rtype: list(Picture)
        """
        item_ids = self.selection()
        pics = [retrieve_picture_by_key(int(pic_id))
                for pic_id in item_ids]
        return pics

    def _is_less(self, item, key):
        other = retrieve_picture_by_key(int(key))
        if self.sort_by_hash:
            return (item.hash, item.path) < (other.hash, other.path)
        return item < other

    def refresh_item(self, pic):
        """Refresh item in tree view with data from pic."""
        self.delete(pic.key)
        self.add_item(pic)

    def _delete_items(self, items, delete_file=False):
        """Delete given pictures.

        :param items: items to delete.
        :type items: [Picture]
        :param delete_file: remove corresponding filesystem files too.
        :type delete_file: bool
        """
        for pic in items:
            groups = retrieve_groups_for_picture(pic)
            for group_ in groups:
                group_.remove_picture(pic)
                save_group(group_)
            delete_picture(pic, delete_file=delete_file)

    def _show_selected_pic_in_external_viewer(self):
        """Show selected pictures in external viewer."""
        pics = self.selected_items()
        import re
        rex = r'[a-z]+://.+'
        for pic in pics:
            if re.match(rex, pic.path):
                webbrowser.open(pic.path)
            else:
                webbrowser.open('file://' + pic.path)

    def _local_path_from_uri(self, path):
        """Convert a file URI to a local path if needed."""
        if path.startswith('file://'):
            parsed = urlparse(path)
            return unquote(parsed.path)
        return path

    def _show_selected_pic_in_finder(self):
        """Reveal selected picture(s) in macOS Finder."""
        pics = self.selected_items()
        for pic in pics:
            path = self._local_path_from_uri(pic.path)
            if path.startswith(('http://', 'https://', 'ftp://')):
                messagebox.showinfo(
                    title='Reveal in Finder',
                    message='Cannot reveal remote URL in Finder: {}'.format(
                        pic.path))
                continue

            if not os.path.exists(path):
                messagebox.showerror(
                    title='Reveal in Finder',
                    message='File not found: {}'.format(path))
                continue

            try:
                subprocess.run(['open', '-R', path], check=True)
            except subprocess.CalledProcessError as exc:
                self.logger.error('Failed to reveal file in Finder: %s', exc)
                messagebox.showerror(
                    title='Reveal in Finder',
                    message='Unable to reveal {} in Finder.'.format(path))

    def _recalculate_selected_pic_hash(self):
        """Recalculate SHA-256 hash for selected picture(s) and save to database."""
        pics = self.selected_items()
        for pic in pics:
            path = self._local_path_from_uri(pic.path)
            if path.startswith(('http://', 'https://', 'ftp://')):
                messagebox.showinfo(
                    title='Recalculate hash',
                    message='Cannot recalculate hash for remote URL: {}'.format(
                        pic.path))
                continue

            if not os.path.exists(path):
                messagebox.showerror(
                    title='Recalculate hash',
                    message='File not found: {}'.format(path))
                continue

            try:
                pic.hash = hash_picture(path)
                save_picture(pic)
            except Exception as exc:
                self.logger.error('Failed to recalculate hash for %s: %s',
                                  path, exc)
                messagebox.showerror(
                    title='Recalculate hash',
                    message='Unable to recalculate hash for {}.'.format(path))


class PictureReferenceEditor(ttk.LabelFrame):
    """Editor for Picture objects."""

    def __init__(self, master, text='Edit picture reference'):
        super().__init__(master, text=text)
        self.picture_ = None
        self.descr_text = None
        self.id_var = tk.IntVar()
        self.name_var = tk.StringVar()
        self.path_var = tk.StringVar()
        self.create_widgets()

    def create_widgets(self):
        """Create widgets for view."""
        self.rowconfigure(0, weight=0)
        self.columnconfigure(1, weight=1)
        ttk.Label(self, text='id').grid(row=0, column=0, sticky=tk.E)
        ttk.Label(self, text='name').grid(row=1, column=0, sticky=tk.E)
        ttk.Label(self, text='path').grid(row=2, column=0, sticky=tk.E)
        ttk.Label(self, text='description').grid(row=3, column=0, sticky=tk.E)
        ttk.Entry(self, textvariable=self.id_var,
                  state='readonly').grid(row=0, column=1, sticky=tk.W)
        ttk.Entry(self, textvariable=self.name_var).grid(row=1, column=1,
                                                         sticky=(tk.E, tk.W))
        ttk.Entry(self, textvariable=self.path_var).grid(row=2, column=1,
                                                         sticky=(tk.E, tk.W))
        self.descr_text = tk.Text(self, width=40, height=5)
        self.descr_text.grid(row=3, column=1, sticky=(tk.E, tk.W))

    @property
    def picture(self):
        """Update picture from editor fields and return it."""
        if self.picture_ is not None:
            try:
                self.picture_.id = self.id_var.get()
            except TclError:
                self.picture_.id = None
            self.picture_.name = self.name_var.get()
            self.picture_.path = self.path_var.get()
            self.picture_.description = self.descr_text.get(1.0, 'end')
        return self.picture_

    @picture.setter
    def picture(self, pic):
        """Put picture into editor. Fill attribute values into editor
        fields."""
        self.clear()
        self.picture_ = pic
        self.id_var.set(pic.key)
        self.name_var.set(pic.name)
        self.path_var.set(pic.path)
        self.descr_text.insert(1.0, pic.description, None)

    def clear(self):
        """Clear entries and remove reference to picture."""
        self.id_var.set('')
        self.name_var.set('')
        self.path_var.set('')
        self.descr_text.delete(1.0, 'end')
        self.picture_ = None


class PictureMetadataEditor(ttk.Frame, Observable):
    """Editor component for picture meta data."""

    def __init__(self, master, **kwargs):
        super().__init__(master, **kwargs)
        self.EVT_ITEM_SAVED = '<<ItemSaved>>'
        Observable.__init__(self, super().bind, {self.EVT_ITEM_SAVED})
        self.master = master
        self.content_frame = None
        self.control_frame = None
        self.tag_selector = None
        self.grp_selector = None
        self.editor = None
        self.save_button = None
        self.picture = None
        self.picture_set = None
        self._original_common_tags = []
        self._original_common_groups = []
        self._create_widgets()
        # add key bindings: use self as (tk-)tag to bind a listener also to all
        # children widgets
        tag_all_children(self, self)
        self.bind('<Meta_L>s', self._save_picture)
        # bind to assignment events to auto-save
        self.tag_selector.bind(self.tag_selector.EVT_ITEM_ASSIGNED,
                               self._save_picture)
        self.tag_selector.bind(self.tag_selector.EVT_ITEM_UNASSIGNED,
                               self._save_picture)
        self.grp_selector.bind(self.grp_selector.EVT_ITEM_ASSIGNED,
                               self._save_picture)
        self.grp_selector.bind(self.grp_selector.EVT_ITEM_UNASSIGNED,
                               self._save_picture)

    def is_mass_assignment(self):
        """Determine if multiple pictures shall be processed.

        :return: True if multiple pictures shall be processed.
        :rtype: bool
        """
        return self.picture is None and self.picture_set is not None

    def _create_widgets(self):
        self.rowconfigure(0, weight=1)
        self.columnconfigure(0, weight=1)
        self._create_content(self)
        self.content_frame.grid(row=0, column=0,
                                sticky=(tk.W, tk.N, tk.E, tk.S))
        self._create_control_frame(self)
        self.control_frame.grid(row=1, column=0, sticky=(tk.W, tk.E))

    def _create_content(self, master):
        self.content_frame = ttk.Frame(master)
        self.content_frame.rowconfigure(0, weight=0)
        self.content_frame.rowconfigure(1, weight=1)
        self.content_frame.rowconfigure(2, weight=1)
        self.content_frame.columnconfigure(0, weight=1)
        self.editor = PictureReferenceEditor(self.content_frame)
        self.editor.grid(row=0, column=0, sticky=(tk.N, tk.E, tk.W))
        left_tree_options = {'open_items': True}
        self.grp_selector = GroupSelector(self.content_frame,
                                          left_tree_options=left_tree_options,
                                          text='Assign group')
        self.grp_selector.grid(row=1, column=0,
                               sticky=(tk.W, tk.N, tk.E, tk.S))
        self.tag_selector = TagSelector(self.content_frame,
                                        left_tree_options=left_tree_options,
                                        text='Assign tags')
        self.tag_selector.grid(row=2, column=0,
                               sticky=(tk.W, tk.N, tk.E, tk.S))

    def bind(self, sequence=None, func=None, add=None):
        """Bind event handlers."""
        Observable.bind(self, sequence, func, add)

    def _create_control_frame(self, master):
        self.control_frame = ttk.Frame(master)
        self.columnconfigure(0, weight=1)
        self.save_button = ttk.Button(self.control_frame, text='save',
                                      command=self._save)
        self.save_button.grid(row=0, column=0)

    def _save_picture(self, _):
        self._save()
        return "break"

    def _save(self):
        """Save current picture or picture set."""
        if self.is_mass_assignment():
            selected_tags = self.tag_selector.selected_items()
            selected_groups = self.grp_selector.selected_items()
            tags_to_add = [tag for tag in selected_tags
                           if tag not in self._original_common_tags]
            tags_to_remove = [tag for tag in self._original_common_tags
                              if tag not in selected_tags]
            common_group_keys = {group.key
                                 for group in self._original_common_groups}
            selected_group_keys = {group.key for group in selected_groups}
            groups_to_add = [group for group in selected_groups
                             if group.key not in common_group_keys]
            groups_to_remove = [group for group in self._original_common_groups
                                if group.key not in selected_group_keys]
            for pic in self.picture_set:
                for tag in tags_to_add:
                    pic.assign_tag(tag)
                for tag in tags_to_remove:
                    pic.remove_tag(tag)
                for group_ in groups_to_add:
                    group_.assign_picture(pic)
                save_picture(pic)
            for group_ in groups_to_remove:
                for pic in self.picture_set:
                    group_.remove_picture(pic)
            for group_ in groups_to_add + groups_to_remove:
                save_group(group_)
        else:
            self.picture = self.editor.picture
            if self.picture.key is None:
                path = self.picture.path
                save_picture(self.picture)
                self.picture = retrieve_picture_by_path(path)
            tags = self.tag_selector.selected_items()
            self.picture.tags = tags
            save_picture(self.picture)
            self._update_groups()
            self.editor.picture = self.picture
            self._call_listeners(self.EVT_ITEM_SAVED, None)

    def _update_groups(self):
        """Remove or add picture from groups according to changes made
        during editing."""
        saved_groups = set(retrieve_groups_for_picture(self.picture))
        edt_groups = set(self.grp_selector.selected_items())
        groups_to_add = edt_groups.difference(saved_groups)
        groups_to_remove = saved_groups.difference(edt_groups)
        for grp in groups_to_add:
            grp.assign_picture(self.picture)
            save_group(grp)
        for grp in groups_to_remove:
            grp.remove_picture(self.picture)
            save_group(grp)

    def load_picture(self, picture_):
        """Load picture into editor.

        :param picture_: the picture to process.
        :type picture_: Picture
        """
        self.picture = picture_
        self.picture_set = None
        self.editor.picture = picture_
        self.tag_selector.load_items(picture_.tags)
        # Retrieve groups the picture is currently assigned to.
        self.grp_selector.load_items(
            retrieve_groups_for_picture(picture_))

    def load_picture_set(self, pictures):
        """Load picture set into editor.

        :param pictures: picture set to process
        :type pictures: [Picture]
        """
        self.picture_set = pictures
        self.picture = None
        self._original_common_tags = common_picture_tags(pictures)
        self._original_common_groups = common_picture_groups(pictures)
        self.tag_selector.load_items(self._original_common_tags)
        self.grp_selector.load_items(self._original_common_groups)

    def clear(self):
        """Clear the editor."""
        self.editor.clear()
        self.picture = None
        self.grp_selector.clear()
        self.tag_selector.clear()
