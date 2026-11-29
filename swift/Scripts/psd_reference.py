"""Render PSD/PSB reference previews exactly as the Python app does.

Reads <dir>/list.tsv (index<TAB>path, written by `picdb-spike psd`) and
writes <dir>/<index>-python.png using picdb.uipictures._open_image_for_display
(psd-tools composite plus ICC-to-sRGB conversion). Decode times are written
to <dir>/python_times.tsv.

Usage (from the repository root):
    pipenv run python swift/Scripts/psd_reference.py <dir>
"""

import os
import sys
import time

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(
    os.path.abspath(__file__))))
sys.path.insert(0, REPO_ROOT)

from picdb.uipictures import _open_image_for_display  # noqa: E402


def main(out_dir):
    with open(os.path.join(out_dir, 'list.tsv'), encoding='utf-8') as lst, \
            open(os.path.join(out_dir, 'python_times.tsv'), 'w',
                 encoding='utf-8') as times:
        for line in lst:
            index, path = line.rstrip('\n').split('\t', 1)
            start = time.perf_counter()
            try:
                img = _open_image_for_display(path)
                img.convert('RGBA').save(
                    os.path.join(out_dir, '{}-python.png'.format(index)))
                status = 'ok'
            except Exception as exc:  # report every failure, keep going
                status = 'error: {}'.format(exc).replace('\t', ' ')
            elapsed = time.perf_counter() - start
            times.write('{}\t{:.3f}\t{}\n'.format(index, elapsed, status))
            print(index, status, '{:.2f}s'.format(elapsed), path)


if __name__ == '__main__':
    main(sys.argv[1])
