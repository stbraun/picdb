# coding=utf-8
"""
Service functions for pictures.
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

import hashlib
import os
from urllib.parse import unquote, urlparse

from .persistence import get_db


def hash_picture(path):
    """Return the SHA-256 hash of the file at path."""
    digest = hashlib.sha256()
    with open(path, 'rb') as picture_file:
        for chunk in iter(lambda: picture_file.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def save_picture(picture):
    """Save given picture to database.

    Takes care for assigned tags.
    """
    if picture.key is None:
        _add_picture(picture)
    else:
        _update_picture(picture)
        _update_tags(picture)


def _update_tags(picture):
    """Remove and add tags according to changes made during editing."""
    saved_tags = set(retrieve_tags_for_picture(picture))
    tags = set()
    for tag in picture.tags:
        current_tag = tag
        while current_tag is not None and current_tag not in tags:
            tags.add(current_tag)
            current_tag = current_tag.parent
    picture.tags = list(tags)
    tags_to_add = tags.difference(saved_tags)
    tags_to_remove = saved_tags.difference(tags)
    add_tags_to_picture(picture, tags_to_add)
    remove_tags_from_picture(picture, tags_to_remove)


def _add_picture(picture):
    database = get_db()
    database.add_picture(picture)


def _update_picture(picture):
    database = get_db()
    database.update_picture(picture)


def delete_picture(picture, delete_file=False):
    """Delete picture and its tag and group assignments.

    :param picture: picture to delete
    :type picture: Picture
    :param delete_file: remove the referenced file from the filesystem.
    :type delete_file: bool
    """
    path = picture.path
    if delete_file:
        if path.startswith('file://'):
            parsed = urlparse(path)
            path = unquote(parsed.path)
        if path.startswith(('http://', 'https://', 'ftp://')):
            raise ValueError('Cannot delete a remote file reference.')

    database = get_db()
    database.delete_picture(picture)

    # Remove the file only once the record is gone, so a failed database
    # delete never leaves a reference to a missing file.
    if delete_file and os.path.exists(path):
        os.remove(path)


def retrieve_picture_by_key(key):
    """Retrieve picture.

    :param key: key of picture
    :type key: int
    :return: picture object
    :rtype: Picture
    """
    database = get_db()
    picture = database.retrieve_picture_by_key(key)
    return picture


def retrieve_picture_by_path(path):
    """Retrieve picture.

    :param path: path to picture
    :type path: str
    :return: picture object
    :rtype: Picture
    """
    database = get_db()
    picture = database.retrieve_picture_by_path(path)
    return picture


def retrieve_filtered_pictures(path, description, limit, groups, tags,
                               excluded_groups=None, excluded_tags=None):
    """Retrieve pictures applying filter.

    :param path: path to picture, may include SQL wildcards
    :type path: str
    :param description: description to picture, may include SQL wildcards
    :type description: str
    :param limit: maximum number of records.
    :type limit: int
    :param groups: groups the pictures shall be assigned to.
    :type groups: [Group]
    :param tags: tags which shall be assigned to the pictures.
    :type tags: [Tag]
    :param excluded_groups: groups which pictures must not be assigned to.
    :type excluded_groups: [Group]
    :param excluded_tags: tags which pictures must not be assigned to.
    :type excluded_tags: [Tag]
    :return: pictures matching given criteria.
    :rtype: [Picture]
    """
    database = get_db()
    pictures = database.retrieve_filtered_pictures(path, description, limit,
                                                  groups, tags,
                                                  excluded_groups,
                                                  excluded_tags)
    return pictures


def retrieve_missing_pictures(pictures=None):
    """Return pictures whose files no longer exist on disk.

    Remote URLs are treated as existing because they are not local filesystem
    paths.

    :param pictures: pictures to check, or None to check all pictures.
    :type pictures: [Picture]
    :return: pictures whose referenced files are missing.
    :rtype: [Picture]
    """
    if pictures is None:
        database = get_db()
        pictures = database.retrieve_all_pictures()
    missing_pictures = []
    for picture in pictures:
        if not _path_exists(picture.path):
            missing_pictures.append(picture)
    return missing_pictures


def retrieve_all_picture_paths():
    """Return the set of paths of all pictures currently registered."""
    database = get_db()
    return database.retrieve_all_picture_paths()


def retrieve_duplicate_pictures():
    """Return pictures sharing a non-null hash, sorted by path."""
    database = get_db()
    return database.retrieve_duplicate_pictures()


def retrieve_pictures_without_tags(limit=None):
    """Return pictures that currently have no assigned tags.

    :param limit: maximum number of records to retrieve
    :type limit: int or None
    :return: pictures without tags.
    :rtype: [Picture]
    """
    database = get_db()
    return database.retrieve_pictures_without_tags(limit)


def _path_exists(path):
    """Check whether a picture path points to an existing local file."""
    if not path:
        return False
    if path.startswith(('http://', 'https://', 'ftp://')):
        return True
    if path.startswith('file://'):
        parsed_path = urlparse(path)
        path = unquote(parsed_path.path)
    return os.path.exists(path)


def add_tag_to_picture(picture, tag):
    """Tag oicture."""
    database = get_db()
    database.add_tag_to_picture(picture, tag)


def add_tags_to_picture(picture, tags):
    """Add set of tags to picture."""
    for tag in tags:
        add_tag_to_picture(picture, tag)


def remove_tag_from_picture(picture, tag):
    """Remove given tag from picture."""
    database = get_db()
    database.remove_tag_from_picture(picture, tag)


def remove_tags_from_picture(picture, tags):
    """Remove given tags from picture."""
    for tag in tags:
        remove_tag_from_picture(picture, tag)


def retrieve_tags_for_picture(picture):
    """Retrieve all tags for picture."""
    database = get_db()
    return database.retrieve_tags_for_picture(picture)


def retrieve_pictures_by_tag(tag_):
    """Retrieve all pictures for given tag."""
    database = get_db()
    return database.retrieve_pictures_by_tag(tag_)


def number_of_pictures():
    """Provide number of pictures currently in database."""
    database = get_db()
    return database.number_of_pictures()
