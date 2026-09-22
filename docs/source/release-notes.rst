=============
Release Notes
=============

**Unreleased**

* Replaced the separate picture import action with **find new pictures**.
  This searches a selected folder, optionally including subfolders, skips
  already registered paths, and imports supported media files up to the
  picture-list record limit.

**Release 1.10.0**

* Picture preview now corrects orientation using the image's EXIF tag.
* Picture preview converts embedded ICC color profiles (e.g. Adobe RGB,
  ProPhoto RGB) to sRGB so colors render correctly on screen.
* Added preview support for Photoshop ``.psd``/``.psb`` files, including
  16-bit images, via the new ``psd-tools`` dependency.
* Added context menu option in the picture list to recalculate the content hash
  (SHA-256) of selected images.
* Added draggable grid separators to resize the Filter, Image list, Editor,
  and Viewer panes in the image tab.
* Fixed group tag filtering: opening a branch in the filtered group tree no
  longer shows sibling groups that don't match the active tag filter.
* Added a confirmation dialog before drag 'n' drop re-parents a group or tag,
  to prevent accidental moves.
* Fixed a crash when deleting tags or groups.
* Reduced picture/group loading time for large libraries by batching tag and
  membership lookups instead of issuing one query per record.

**Release 1.0.1**

* Deployment as macOS app.


**Release 1.0.0**

First step.

* Import picture references.
* Create hierarchical groups and tags.
* Assign pictures to groups.
* Assign tags to pictures.
* Support assignment to multiple pictures at once.
