# coding=utf-8
"""
Base class for entities.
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


class Entity:
    """An abstract entity."""

    def __init__(self, key, name, description):
        self.key = key
        self.name = name
        self.description = description

    def __str__(self):
        return '<{} ({})>'.format(self.name, self.key)

    def __repr__(self):
        return self.__str__()

    def __eq__(self, other):
        # Identity is the database key: identifiers are only unique among
        # siblings, so two tags/groups may share a name under different
        # parents. Unsaved entities (key None) are only equal to themselves.
        if not isinstance(other, Entity) or type(self) is not type(other):
            return False
        if self.key is None or other.key is None:
            return self is other
        return self.key == other.key

    def __lt__(self, other):
        return self.name < other.name

    def __hash__(self):
        if self.key is None:
            return id(self)
        return hash((type(self).__name__, self.key))
