# coding=utf-8
"""
An entity for a group of pictures.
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
from .entity import Entity


class Group(Entity):
    """A series of pictures."""

    def __init__(self, key, name, description,
                 pictures=None, parent=None):  # noqa
        super().__init__(key, name, description)
        self._parent = parent
        self._children = []
        # Currently assigned pictures. May not be saved yet.
        if pictures is None:
            self._pictures = []
        else:
            self._pictures = pictures
        # Currently assigned tags. May not be saved yet.
        self._tags = []

    @property
    def pictures(self):
        """Get pictures assigned to this group.

        :return: pictures assigned to group.
        :rtype: [Picture]
        """
        return self._pictures

    @pictures.setter
    def pictures(self, pictures_):
        """Replace the complete picture set of this group.

        :param pictures_: complete set of pictures to assign to the group.
        :type pictures_: [Picture]
        """
        self._pictures = pictures_

    def __iter__(self):
        """Make Group iterable."""
        return iter(self._pictures)

    def __len__(self):
        """Determine number of pictures assigned to group."""
        return len(self._pictures)

    def __bool__(self):
        """A group is truthy even without pictures (despite __len__)."""
        return True

    @property
    def parent(self):
        """Get parent."""
        return self._parent

    @property
    def tags(self):
        """Get tags assigned to this group.

        :return: tags assigned to group.
        :rtype: [Tag]
        """
        return self._tags

    @tags.setter
    def tags(self, tags_):
        """Replace the complete tag set of this group.

        :param tags_: complete set of tags to assign to the group.
        :type tags_: [Tag]
        """
        self._tags = tags_

    def assign_tag(self, tag_):
        """Assign a single tag to the group.

        You must save the group to persist this assignment.

        :param tag_: tag to assign
        :type tag_: Tag
        """
        if tag_ not in self._tags:
            self._tags.append(tag_)

    def remove_tag(self, tag_):
        """Remove given tag from group.

        If the tag was not assigned, this operation is ignored.
        You must save the group to persist this assignment.

        :param tag_: tag to remove
        :type tag_: Tag
        """
        if tag_ in self._tags:
            self._tags.remove(tag_)


    @parent.setter
    def parent(self, parent_):
        """Set parent.

        :param parent_: the parent group
        :type parent_: Group
        """
        self._parent = parent_

    def assign_picture(self, picture_):
        """Assign a single picture to the group.

        You must save the group to persist this assignment.

        :param picture_: picture to remove
        :type picture_: Picture
        """
        if picture_ not in self._pictures:
            self._pictures.append(picture_)

    def remove_picture(self, picture_):
        """Remove given picture from group.

        If the tag was not assigned, this operation is ignored.
        You must save the group to persist this assignment.

        :param picture_: picture to remove
        :type picture_: Picture
        """
        if picture_ in self._pictures:
            self._pictures.remove(picture_)

    @property
    def children(self):
        """Get children."""
        return self._children

    @children.setter
    def children(self, children_):
        """Set children. Note that the given list overwrites all children of
        this group. So always add all children when using this method."""
        self._children = children_
