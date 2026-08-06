# coding=utf-8
"""Tests for selector helpers."""

from picdb.selector import Selector


class FakeButton(object):
    """Minimal button stub."""

    def __init__(self):
        self.kwargs = {}

    def configure(self, **kwargs):
        self.kwargs.update(kwargs)


class FakeTree(object):
    """Minimal tree stub with expansion state."""

    def __init__(self):
        self._children = {'': ['root']}
        self._children['root'] = ['child']
        self._states = {'root': True, 'child': True}

    def get_children(self, parent=None):
        parent_key = '' if parent is None else parent
        return list(self._children.get(parent_key, []))

    def item(self, item_id, *args, **kwargs):
        if args:
            if args[0] == 'open':
                return self._states.get(item_id, False)
        if 'open' in kwargs:
            self._states[item_id] = kwargs['open']
        return {'open': self._states.get(item_id, False)}


def test_toggle_tree_state_flips_expansion_and_button_label():
    selector = Selector.__new__(Selector)
    tree = FakeTree()
    button = FakeButton()

    selector._toggle_tree_state(tree, button)

    assert tree.item('root')['open'] is False
    assert tree.item('child')['open'] is False
    assert button.kwargs['text'] == 'unfold'

    selector._toggle_tree_state(tree, button)

    assert tree.item('root')['open'] is True
    assert tree.item('child')['open'] is True
    assert button.kwargs['text'] == 'fold'
