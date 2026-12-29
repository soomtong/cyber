#!/usr/bin/env python3
"""Checks the module pages of docs/std (task docs:check).

    python3 src/tools/check_std_docs.py                  every page, and that no module lacks one
    python3 src/tools/check_std_docs.py retry csv        only these pages

A `cy` block is a whole program and has to pass `cyber check`. A block with `use test` is also run, in an empty
temporary directory, and has to exit with 0: the assertions keep what the page claims true.

A block right after a line `From [examples/x.cy](../../examples/x.cy):` is an excerpt. It is not compiled. Its
lines have to be in the linked file, one after another, so a page cannot quote code that has changed. The indent
that all its lines share may be left out.

A relative link has to lead to a file.
"""

import glob
import os
import re
import subprocess
import sys
import tempfile
import textwrap
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PAGES = os.path.join(ROOT, 'docs', 'std')
# `CYBER=path` checks with another executable. A ReleaseSafe build is many times faster than a Debug one.
CYBER = os.path.abspath(os.environ.get('CYBER') or os.path.join(ROOT, 'zig-out', 'bin', 'cyber'))
# `libc` holds the raw bindings that `os` is built on.
INTERNAL = {'libc'}
# The pages are checked side by side.
JOBS = min(6, os.cpu_count() or 1)

EXCERPT = re.compile(r'^From \[[^\]]+\]\(([^)#]+)\):$')
LINK = re.compile(r'\]\(([^)#\s]+)(#[^)]*)?\)')


def modules():
    names = (os.path.basename(p)[:-3] for p in glob.glob(os.path.join(ROOT, 'src', 'std', '*.cy')))
    # `os.linux.cy` and the like are parts of `os`.
    return sorted(n for n in names if '.' not in n and n not in INTERNAL)


def anchors(path):
    """The ids that docs/gen-docs.cy gives the headings of a Markdown file."""
    ids, count, fence = set(), {}, None
    for line in open(path).read().split('\n'):
        if fence:
            # Only the marker alone closes a block: a line of code can begin with it.
            if line.strip() == fence:
                fence = None
            continue
        opening = re.match(r'\s*(```|~~~)', line)
        if opening:
            fence = opening.group(1)
        elif re.match(r'#{1,6} ', line):
            slug = re.sub(r'[`./$\[\]#]', '', line.lstrip('#').strip()).replace(' ', '-').lower()
            number = count.get(slug, 0)
            count[slug] = number + 1
            ids.add('%s-%d' % (slug, number) if number else slug)
    return ids


def contains(source, block):
    """Whether the lines of `block` follow each other in `source`, ignoring the indent they share."""
    want = textwrap.dedent('\n'.join(block)).split('\n')
    have = source.split('\n')
    for i in range(len(have) - len(want) + 1):
        got = textwrap.dedent('\n'.join(have[i:i + len(want)])).split('\n')
        if [l.rstrip() for l in got] == [l.rstrip() for l in want]:
            return True
    return False


def run(command, source):
    with tempfile.TemporaryDirectory() as tmp:
        with open(os.path.join(tmp, 'main.cy'), 'w') as f:
            f.write(source)
        try:
            res = subprocess.run([CYBER] + command + ['main.cy'], capture_output=True, text=True, timeout=60,
                                 cwd=tmp, stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            return 'timed out after 60 s'
        return '' if res.returncode == 0 else (res.stdout + res.stderr).strip()


def check_page(path):
    errors = []
    lines = open(path).read().split('\n')
    excerpt = None
    prose = []
    i = 0
    while i < len(lines):
        line = lines[i]
        fence = re.match(r'^(```|~~~)\s*(\w*)', line)
        if not fence:
            prose.append((i + 1, line))
            m = EXCERPT.match(line)
            if m:
                excerpt = m.group(1)
            elif line.strip():
                excerpt = None
            i += 1
            continue
        j = i + 1
        while j < len(lines) and not lines[j].startswith(fence.group(1)):
            j += 1
        block = lines[i + 1:j]
        if fence.group(2) == 'cy':
            if excerpt:
                target = os.path.join(os.path.dirname(path), excerpt)
                if os.path.isfile(target) and not contains(open(target).read(), block):
                    errors.append((i + 1, 'the excerpt is not in %s' % excerpt))
            else:
                source = '\n'.join(block) + '\n'
                error = run(['check'], source)
                if not error and re.search(r'^use +test\b', source, re.M):
                    error = run([], source)
                if error:
                    errors.append((i + 1, error))
        excerpt = None
        i = j + 1
    for num, line in prose:
        for target, anchor in LINK.findall(re.sub(r'`[^`]*`', '', line)):
            if '://' in target:
                continue
            file = os.path.join(os.path.dirname(path), target)
            if not os.path.exists(file):
                errors.append((num, 'broken link: %s' % target))
            elif anchor and file.endswith('.md') and anchor[1:] not in anchors(file):
                errors.append((num, 'broken anchor: %s%s' % (target, anchor)))
    return errors


def main():
    if not os.access(CYBER, os.X_OK):
        sys.exit('%s is missing; run `task build`.' % CYBER)
    names = sys.argv[1:]
    failed = 0
    if not names:
        names = modules()
        index = open(os.path.join(PAGES, 'README.md')).read()
        for name in names:
            if '(%s.md)' % name not in index:
                print('docs/std/README.md: no link to %s.md' % name)
                failed += 1
        embedded = open(os.path.join(PAGES, 'pages.zig')).read()
        for name in names:
            if '@embedFile("%s.md")' % name not in embedded:
                print('docs/std/pages.zig: %s.md is not embedded' % name)
                failed += 1
        pages = (os.path.basename(p)[:-3] for p in glob.glob(os.path.join(PAGES, '*.md')))
        for name in sorted(set(pages) - set(names) - {'README'}):
            print('docs/std/%s.md: there is no module `%s`' % (name, name))
            failed += 1
        errors = check_page(os.path.join(PAGES, 'README.md'))
        for num, error in errors:
            print('docs/std/README.md:%d: %s' % (num, error))
        failed += len(errors)
    paths = [os.path.join(PAGES, name + '.md') for name in names]
    with ThreadPoolExecutor(JOBS) as pool:
        results = list(pool.map(lambda path: check_page(path) if os.path.isfile(path) else None, paths))
    for name, result in zip(names, results):
        if result is None:
            print('docs/std/%s.md: missing' % name)
            failed += 1
            continue
        for num, error in result:
            print('docs/std/%s.md:%d: %s' % (name, num, error))
            failed += 1
    print('%d pages, %d problems' % (len(names), failed))
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
