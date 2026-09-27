---
name: picdb-ui
description: 'Develop, debug, and enhance PicDB UI components with Tkinter and ttk. Use when modifying HierarchicalTreeView, FilteredTreeView, Selectors, dialog placement near mouse, lazy-loading tree nodes, or handling Observable events.'
user-invocable: true
---

# PicDB UI Architecture & Conventions

## When to Use
- Working with UI views (`uipictures.py`, `uigroups.py`, `uitags.py`, `uimasterdata.py`, `selector.py`).
- Creating or updating tree views (`HierarchicalTreeView`, `FilteredTreeView`).
- Adding modal dialogs, confirmation prompts, or context menus.
- Implementing drag-and-drop or lazy-loading tree behaviors.

## Key UI Components & Patterns

### 1. Tree Views & Hierarchy
- `HierarchicalTreeView` (`picdb/uimasterdata.py`):
  - **Subnode Auto-Fold**: `_collapse_descendants(node)` folds all child nodes when a parent node is expanded via `<<TreeviewOpen>>`.
  - **Lazy Loading**: Subclasses assign a loader function to `self._lazy_child_loader = self._load_lazy_children`.
  - **Tree Clearing**: `clear()` must reset `_lazy_loaded_nodes` so reloads don't reuse stale expansion state.
- `FilteredTreeView` (`picdb/uimasterdata.py`):
  - Base class for search/filter panels with limit controls.
  - Subclasses implement `_retrieve_items()`, `_create_filter_frame()`, and `selected_items()`.

### 2. Dialog Placement Near Cursor
- Do **not** use default centered `messagebox` prompts for contextual user actions (delete confirmation, DND confirmation).
- Use `PicTreeView._position_dialog_near_mouse(dialog, widget)` to display dialogs close to the pointer coordinates, constrained within the screen bounds.

### 3. Drag-and-Drop Confirmation
- Re-parenting items via drag-and-drop requires user confirmation (`_confirm_dnd_action`) to avoid accidental moves.

### 4. Observable Events
- Use `Observable` (`picdb/uicommon.py`) for decoupled view notifications:
  - `<<ItemSelected>>`, `<<ItemDeleted>>`, `<<ItemAssigned>>`, `<<ItemUnassigned>>`.

### 5. Picture Search Include/Exclude Filters
- Picture search selectors enable an optional excluded pane with `allow_exclude=True`.
- Included and excluded entities are mutually exclusive in the selector.
- Pass included and excluded `Group`/`Tag` objects separately to `retrieve_filtered_pictures()`; persistence applies ID-based `NOT EXISTS` predicates for exclusions.

### 6. Color Profile & Orientation in Image Previews
- Use `_open_image_for_display(path)` in `uipictures.py`:
  - Normalizes EXIF orientation with `ImageOps.exif_transpose()`.
  - Converts embedded ICC color profiles (e.g. Adobe RGB) to sRGB using `ImageCms` for accurate Tkinter canvas rendering.
  - Delegates `.psd`/`.psb` files to `psd-tools` (`PSDImage.open(path).composite()`) when available.

### 7. Image Tab Pane Resizing
- The image tab uses draggable `tk.Frame` grid separators rather than nested `PanedWindow` widgets because nested classic Tk paned windows rendered unreliably on macOS.
- The four visible areas are grouped as two independently resizable pairs: Filter/Image list and Editor/Viewer.
- Resize handlers must use captured mouse deltas, explicit integer grid sizes, minimum pane widths, and mouse capture/release so dragging remains stable after the pointer leaves the separator.

### 8. Discovering New Pictures
- The picture management toolbar uses `find_new_pictures()` as the import
  workflow; do not add a separate file-by-file import button.
- Prompt for a folder with `filedialog.askdirectory()` and ask whether the
  search should recurse into subfolders before scanning.
- Use `MEDIA_FILE_EXTENSIONS` for supported media types and
  `_scan_folder_for_new_media()` to apply the existing-path and max-records
  filters.
- `_scan_folder_for_new_media()` collects candidates across the whole scan
  (all subfolders when recursive) and sorts them by path before applying the
  max-records limit; never cut off during the directory walk itself, since
  walk order across subdirectories is not guaranteed to be sorted.
- Import candidates through `hash_picture()` and `save_picture()` so duplicate
  handling remains consistent with the rest of the application.

### 9. Picture List Ordering
- Displayed picture list records must be ordered by `path` ascending.
- Apply the ordering before any record limit so the limit selects the earliest
  paths consistently.
- `clear_selection()` (reset selection) resets filters and selectors to
  defaults and empties the picture list; it must not reload it. The list is
  only filled by an explicit action ("load pictures", "find ..." functions).
- "load pictures" (`load_items()`) always replaces the current list with the
  result of the current selection criteria.

### 10. Hierarchical Assignments
- Selector results represent explicit assignments; before calculating changes,
  expand selected tags and groups through their ancestor chains.
- Apply the same ancestor expansion when assigning tags or groups to multiple
  pictures; never calculate removals from explicit selections alone.
- Keep the persistence rules for ancestor, descendant, and shared-ancestor
  handling in `picdb-persistence` as the authoritative source.
