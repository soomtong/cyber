#!/usr/bin/env python3
"""Checks the `cy` code blocks of docs/docs.md with `cyber check`.

    python3 src/tools/check_doc_examples.py            compare with the baseline (task docs:check)
    python3 src/tools/check_doc_examples.py --update   rewrite the baseline
    python3 src/tools/check_doc_examples.py --list     print every block that does not compile

Many blocks of the manual are not whole programs: a fragment uses a name that an earlier block declared, and
an example of a compile error is meant to fail. So a failure alone says nothing. The baseline
(docs/examples-baseline.tsv) records the first line of the error of each block that does not compile. The
check fails when a block starts to fail, fails in another way, or no longer fails. Read the difference: a
block that should compile is fixed in docs.md, and an intended change is recorded with --update.

A block is named by the heading above it and its position below that heading (`strings#2`), so that editing
one section does not rename the blocks of the others. A block that only lacks the `use` of a standard module
is checked again with the import added, since the manual often leaves it out.
"""

import argparse
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DOCS = os.path.join(ROOT, 'docs', 'docs.md')
BASELINE = os.path.join(ROOT, 'docs', 'examples-baseline.tsv')

# The blocks are checked side by side, each by its own process. More would crowd out other work on the machine.
JOBS = min(6, os.cpu_count() or 1)

MISSING = re.compile(r'(?:Undeclared variable|Cannot find the symbol|Undeclared symbol) `(\w+)`')


def std_modules():
    names = {'meta', 'c', 'cy'}
    for name in os.listdir(os.path.join(ROOT, 'src', 'std')):
        if name.endswith('.cy'):
            names.add(name[:-3])
    return names


def slug(title):
    return re.sub(r'[^a-z0-9]+', '-', title.lower()).strip('-')


def blocks(text):
    """Yields (key, line number, source) for each `cy` block."""
    lines = text.split('\n')
    heading = 'top'
    count = {}
    i = 0
    while i < len(lines):
        line = lines[i]
        # A fence can be indented, inside a list item. Its body is then indented by as much.
        fence = re.match(r'^(\s*)(```|~~~)\s*(\w*).*$', line)
        if fence:
            indent = fence.group(1)
            j = i + 1
            while j < len(lines) and not lines[j].strip().startswith(fence.group(2)):
                j += 1
            if fence.group(3) == 'cy':
                count[heading] = count.get(heading, 0) + 1
                body = [l[len(indent):] if l.startswith(indent) else l for l in lines[i + 1:j]]
                yield '%s#%d' % (heading, count[heading]), i + 2, '\n'.join(body) + '\n'
            i = j + 1
            continue
        if line.startswith('#'):
            heading = slug(line.lstrip('#'))
        i += 1


def first_error(output, tmp):
    output = output.replace(tmp + os.sep, '').replace(tmp, '.')
    for line in output.split('\n'):
        if 'Error' in line or line.startswith('panic'):
            return line.strip()
    return (output.strip().split('\n') or [''])[0].strip()


def check(cyber, source, modules):
    """Returns '' when the block compiles, or the first line of its error."""
    with tempfile.TemporaryDirectory() as tmp:
        return check_in(cyber, source, os.path.realpath(tmp), modules)


def check_in(cyber, source, tmp, modules):
    # An import from a URL would fetch it.
    if re.search(r"use\s+\w*\s*'https?://", source):
        return 'skipped: imports a URL'
    path = os.path.join(tmp, 'main.cy')
    added = []
    while True:
        with open(path, 'w') as f:
            f.write(source)
        try:
            res = subprocess.run([cyber, 'check', path], capture_output=True, text=True, timeout=60, cwd=tmp)
        except subprocess.TimeoutExpired:
            return 'timeout'
        if res.returncode == 0:
            return ''
        error = first_error(res.stdout + res.stderr, tmp)
        missing = MISSING.search(error)
        if not missing or missing.group(1) not in modules or missing.group(1) in added or len(added) >= 6:
            return error
        added.append(missing.group(1))
        source = 'use %s\n%s' % (missing.group(1), source)


def read_baseline():
    result = {}
    if not os.path.exists(BASELINE):
        return result
    with open(BASELINE) as f:
        for line in f:
            line = line.rstrip('\n')
            if not line or line.startswith('#'):
                continue
            key, _, error = line.partition('\t')
            result[key] = error
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('--update', action='store_true', help='rewrite the baseline')
    parser.add_argument('--list', action='store_true', help='print every block that does not compile')
    parser.add_argument('--cyber', default=os.path.join(ROOT, 'zig-out', 'bin', 'cyber'), help='the executable to check with')
    args = parser.parse_args()

    if not os.path.exists(args.cyber):
        sys.exit('Missing %s. Build it with `task build`.' % args.cyber)

    modules = std_modules()
    with open(DOCS) as f:
        text = f.read()

    failing = {}
    where = {}
    found = list(blocks(text))
    total = len(found)
    with ThreadPoolExecutor(JOBS) as pool:
        errors = pool.map(lambda block: check(args.cyber, block[2], modules), found)
        for (key, line, _), error in zip(found, errors):
            where[key] = line
            if error:
                failing[key] = error

    if args.list:
        for key, error in failing.items():
            print('docs/docs.md:%d  %s  %s' % (where[key], key, error))
        return

    if args.update:
        with open(BASELINE, 'w') as f:
            f.write('# The blocks of docs/docs.md that do not compile, with the first line of the error.\n')
            f.write('# Written by `python3 src/tools/check_doc_examples.py --update`. See that file.\n')
            for key, error in failing.items():
                f.write('%s\t%s\n' % (key, error))
        print('%d blocks, %d do not compile. The baseline is rewritten.' % (total, len(failing)))
        return

    baseline = read_baseline()
    problems = []
    for key, error in failing.items():
        if key not in baseline:
            problems.append('docs/docs.md:%d  %s  new failure: %s' % (where[key], key, error))
        elif baseline[key] != error:
            problems.append('docs/docs.md:%d  %s  the error changed:\n    was: %s\n    now: %s' % (where[key], key, baseline[key], error))
    for key in baseline:
        if key not in failing:
            line = where.get(key)
            if line is None:
                problems.append('%s  is in the baseline, but the manual has no such block' % key)
            else:
                problems.append('docs/docs.md:%d  %s  compiles now, but the baseline has an error for it' % (line, key))

    for problem in problems:
        print(problem)
    print('%d blocks, %d do not compile, %d differ from the baseline.' % (total, len(failing), len(problems)))
    if problems:
        print('Fix docs/docs.md, or record an intended change with --update.')
        sys.exit(1)


if __name__ == '__main__':
    main()
