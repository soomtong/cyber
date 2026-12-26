#!/usr/bin/env python3
"""Checks that each domain example under `examples/<category>/` behaves like the original beside it.

Runs `examples/<name>.cy` and `examples/<category>/<name>.cy` with the same arguments and input, and compares the exit
code, stdout, stderr and, for the examples that change files, the tree that they leave. Then it runs the domain tests
(`examples/<category>/domain_test.cy`).

    src/tools/check_domain_examples.py [--cyber zig-out/bin/cyber] [filter]
"""
import argparse, concurrent.futures, os, pathlib, re, stat, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXAMPLES = ROOT / 'examples'


def state_of(path):
    """The kind and the permissions of `path`, and what is in it. A link is not followed."""
    st = path.lstat()
    if stat.S_ISLNK(st.st_mode):
        return ('link', os.readlink(path))
    if stat.S_ISREG(st.st_mode):
        return ('file', oct(st.st_mode), path.read_bytes(), int(st.st_mtime))
    return (stat.filemode(st.st_mode),)


def run(cyber, script, args, stdin, tree, merged=False):
    """The result of one run in a directory of its own: what it printed, its exit code and the files that it left.
    `merged` puts stdout and stderr together, to see their order."""
    with tempfile.TemporaryDirectory(prefix='domain-examples-') as tmp:
        cwd = pathlib.Path(tmp).resolve()
        for name, (text, mtime) in tree.items():
            path = cwd / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
            os.utime(path, (mtime, mtime))
        p = subprocess.run([cyber, script, *args], input=stdin.encode(), stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT if merged else subprocess.PIPE, cwd=cwd, timeout=50)
        left = {}
        for path in sorted(cwd.rglob('*')):
            left[str(path.relative_to(cwd))] = state_of(path)
        # The directory of a run has a random name.
        out, err = (s.decode(errors='replace').replace(str(cwd), '<cwd>') for s in (p.stdout, p.stderr or b''))
        if merged:
            return {'stdout and stderr together': out}
        return {'exit code': p.returncode, 'stdout': out, 'stderr': err, 'files': left}


def files(*pairs, mtime=1_700_000_000):
    return {name: (text, mtime) for name, text in pairs}


# What differs on every run. The time in the column of `site_checker` keeps its width, so that the columns are compared.
PORTS = [(r'127\.0\.0\.1:\d+', '127.0.0.1:PORT'), (r'\b\d+/tcp', 'PORT/tcp'), (r'\(\d+\)', '(PORT)')]
BLANKS = {
    'network': [(r' *\d+ ms(?=  )', lambda m: 'T' * len(m[0])), (r'(?<= in )[\d.]+(ms|s)(?=\.)', 'TIME')],
    'measure': [(r'rings at \d\d:\d\d:\d\d', 'rings at TIME')],
}

LOG = '\n'.join([
    '10.0.0.1 - - [21/Dec/2026:09:00:00 +0000] "GET /a?q=1 HTTP/1.1" 200 1500 "-" "curl/8" 0.010',
    '10.0.0.2 - - [21/Dec/2026:09:30:00 +0000] "GET /a HTTP/1.1" 404 - "-" "" 0.500',
    '10.0.0.1 - - [22/Dec/2026:23:00:00 +0000] "POST /b HTTP/1.1" 502 2000000 "-" "curl/8"',
    '10.0.0.3 - - [22/Dec/2026:23:01:00 +0000] "GET /c HTTP/1.1" 301 7',
    'not a log line', '']) + '\n'
PHOTOS = files(('d/IMG_1.JPG', 'one'), ('d/IMG_2.JPG', 'two'), ('d/x.txt', 'x'), ('d/.hid.JPG', 'h'), ('d/taken.jpg', 't'))
SCANS = files(('d/scan-2.png', 'two'), ('d/scan-3.png', 'three'))
COPY = {**files(('s/a.txt', 'new text'), ('s/same.txt', 'same'), ('s/sub/b.txt', 'b')),
        **files(('t/a.txt', 'old'), ('t/same.txt', 'same'), ('t/gone/c.txt', 'c'), ('t/extra.txt', 'e'))}
DUPS = files(('r/a.txt', 'same text'), ('r/b.txt', 'same text'), ('r/c.txt', 'other txt'), ('r/sub/d.txt', 'same text'),
             ('r/big1', 'x' * 5000), ('r/big2', 'x' * 5000), ('r/empty1', ''), ('r/empty2', ''))
LIBRARY_LOG = '\n'.join(['# a comment', '2026-01-01 ann borrow B1', '2026-01-01 ann borrow B9', '2026-01-02 ann borrow B1',
                         '2026-01-02 ben renew B1', '2026-01-03 ann renew B1', '2026-01-04 ann renew B1',
                         '2026-03-04 ann return B1', '2026-03-04 ann return B1']) + '\n'

# For each example: the runs, each as (arguments, stdin, files). The network examples also have what to blank out.
CASES = {
    'money/account': [([], '', {})],
    'money/vending_machine': [
        (['insert 100 25', 'select B1', 'insert 25', 'select A1', 'refund'], '', {}),
        (['list', 'insert 3 x 100', 'select B2', 'select Z9', 'select A2', 'select', 'restock B2 2', 'insert 100',
          'select b2', 'restock Z 1', 'restock A1 0', 'restock A1', 'refund', 'dance', '', 'quit', 'list'], '', {}),
        (['insert 100', 'select B1', 'insert 100', 'select B1', 'restock B1 9', 'select B1', 'list'], '', {}),
        ([], 'insert 100\nselect a1\nlist\nquit\nlist\n', {}),
    ],
    'money/tax': [(a, '', {}) for a in (
        ['19.99', 'US-CA'], ['100', 'kr'], ['250', '8.875%'], ['x', 'KR'], ['1.234', 'KR'], ['10', 'ZZ'], ['10', '101%'],
        ['10', 'x%'], ['10', '-1%'], ['1000000000', 'JP'], ['1000000000.01', 'JP'], ['.5', '.5%'], ['5.', '0%'], ['', 'KR'], ['1'])]
        + [([], '10\nkr\n', {}), ([], 'x\n', {}), ([], '10\nzz\n', {}), ([], '', {})],
    'money/mortgage': [(a, '', {}) for a in (
        ['payment', '300000', '6.5', '30'], ['payoff', '300000', '6.5', '2500'], ['payment', '1200', '0', '1'],
        ['payment', '1000', '5', '0.01'], ['payoff', '300000', '6.5', '100'], ['payoff', '300000', '6.5', '1625.01'],
        ['payoff', '300000', '6.5', '1626'], ['payoff', '100', '0', '30'], ['payment', '1', '2'], ['payment', 'x', '1', '1'],
        ['payment', '0', '1', '1'], ['payment', '1', '-1', '1'], ['payment', '1', '1', '51'], ['payoff', '1', '1', '0'],
        ['payment', 'nan', '1', '1'], ['rent'],
        ['payment', '0.004', '5', '1'], ['payoff', '0.004', '5', '1'], ['payoff', '0.004', '5', '0.004'])]
        + [([], 'payoff\n1000\n5\n100\n', {}), ([], 'payment\n1000\nx\n', {}), ([], '', {}), ([], 'payment\n', {})],
    'money/change': [(a, '', {}) for a in (
        ['12.34', '20'], ['0', '188.91'], ['20', '12.34'], ['x', '1'], ['-1', '1'], ['1', '0'], ['1.234', '2'], ['nan', '1'],
        ['1', '1000000.5'], ['5', '5'], ['1'])] + [([], '12.34\n20\n', {}), ([], 'x\n20\n', {}), ([], '1\n', {})],
    'money/card_check': [(a, '', {}) for a in (
        ['4111111111111111', '3782 822463 10005'], ['4111111111111112'], ['411x'], ['4111'], ['9999999999999995'],
        ['6011-0009-9013-9424', '5555555555554444', '3530111333300000', '2223003122003222'], ['', ' '])]
        + [([], '4111-1111-1111-1111\n\n4111\n', {}), ([], '4111\n378282246310005\n', {})],
    'records/library': [([], '', {}), (['-today=2026-04-01'], '', {}), (['-today=x'], '', {}), (['none.txt'], '', {}),
        (['log.txt'], '', files(('log.txt', LIBRARY_LOG))), (['-today=2026-01-09', 'log.txt'], '', files(('log.txt', '\n'))),
        (['log.txt'], '', files(('log.txt', '\n'))), (['log.txt'], '', files(('log.txt', '2026-01-01 ann eat B1\n'))),
        (['log.txt'], '', files(('log.txt', '2026-13-01 ann borrow B1\n')))],
    'measure/units': [(a, '', {}) for a in (
        ['5', 'km', 'mi'], ['98.6', 'F', 'C'], ['-40', 'c', 'f'], ['-1', 'K', 'C'], ['1', 'km', 'kg'], ['x', 'm', 'm'],
        ['1', 'parsec', 'm'], ['1', 'm', 'parsec'], ['1e16', 'm', 'm'], ['nan', 'm', 'm'], ['1', 'm'], ['3', 'yr', 'wk'])]
        + [([], '2\ncup\nml\n', {}), ([], 'x\n', {}), ([], '2\ncup\n', {})],
    'measure/distance': [(a, '', {}) for a in (
        ['Seoul', 'Tokyo'], ['new york', 'London', 'mi'], ['37.57,126.98', '-33.87,151.21', 'NMI'], ['Seoul', 'seoul'],
        ['Atlantis', 'Seoul'], ['91,0', 'Seoul'], ['1,2,3', 'Seoul'], ['nan,0', 'Seoul'], ['Seoul', 'Tokyo', 'ft'], ['Seoul'],
        ['Tokyo', 'San Francisco', ''])] + [([], 'Seoul\nParis\n\n', {}), ([], 'x\n', {}), ([], 'Seoul\nParis\n', {})],
    'measure/alarm': [(a, '', {}) for a in (
        ['0s'], ['0.2s', 'Tea', 'is', 'ready.'], ['25:00'], ['7:5:3:1'], ['7:xx'], ['soon'], ['-5s'], ['8d'], ['200h'])]
        + [([], '0s\n', {}), ([], 'x\n', {}), ([], '', {})],
    'files/bulk_rename': [([], '', {}),
        (['d', r'IMG_(\d+)\.JPG', 'holiday-###.jpg'], '', PHOTOS), (['-apply', 'd', r'IMG_(\d+)\.JPG', 'holiday-###.jpg'], '', PHOTOS),
        (['-apply', 'd', r'IMG_\d+\.JPG', 'one.jpg'], '', PHOTOS), (['-apply', 'd', r'IMG_1\.JPG', 'taken.jpg'], '', PHOTOS),
        (['-apply', 'd', r'IMG_1\.JPG', 'a/b'], '', PHOTOS), (['-apply', 'd', r'IMG_1\.JPG', ''], '', PHOTOS),
        (['-apply', 'd', r'(.+)\.JPG', '$1.jpg'], '', PHOTOS), (['-apply', 'd', r'scan-\d+\.png', 'scan-#.png'], '', SCANS),
        (['-apply', 'd', 'nothing', 'x'], '', PHOTOS), (['-apply', 'd', '(', 'x'], '', PHOTOS), (['none', 'a', 'b'], '', {}),
        (['-apply', 'd', r'IMG_1\.JPG', 'z'], '', {**PHOTOS, **files(('d/.bulk-rename/0', 'stuck'))}), (['d'], '', PHOTOS)],
    # `dup_finder` reports the files that it cannot read later than the original, but still before the groups.
    'files/dup_finder': [([], '', {}), (['r'], '', DUPS), (['-min=100', 'r'], '', DUPS), (['r/', 'r/sub'], '', DUPS),
        (['-min=x', 'r'], '', DUPS), (['r', 'none'], '', DUPS), (['r/sub'], '', DUPS)],
    'files/copy_tree': [([], '', {}), (['s', 't'], '', COPY), (['-delete', 's', 't'], '', COPY), (['-delete', '-dry', 's', 't'], '', COPY),
        (['s', 'new/deep'], '', COPY), (['-dry', '-delete', 's', 'new'], '', COPY), (['s', 's/sub'], '', COPY), (['s/sub', 's'], '', COPY),
        (['none', 't'], '', COPY), (['s', 's/a.txt'], '', COPY), (['s'], '', COPY),
        (['-delete', 's', 't'], '', files(('s/a/x', 'x'), ('s/b', 'b'), ('t/a', 'file'), ('t/b/y', 'y')))],
    'network/site_checker': [([], '', {}), (['-timeout=x', 'a'], '', {}), (['-file=none'], '', {}), (['-file=f'], '', files(('f', '# no\n\n'))),
        (['-timeout=2s', 'http://127.0.0.1:1/'], '', {}), (['http://'], '', {})],
    'network/port_scanner': [([], '', {}), (['127.0.0.1', '1-3,2'], '', {}), (['127.0.0.1', '1-20'], '', {}), (['127.0.0.1', '3-1'], '', {}),
        (['127.0.0.1', '+5'], '', {}), (['127.0.0.1', '0'], '', {}), (['-workers=0', '127.0.0.1', '1'], '', {}),
        (['-timeout=x', '127.0.0.1', '1'], '', {}), (['127.0.0.1'], '', {})],
    'network/whois': [([], '', {}), (['a', 'b'], '', {})],
    'data/log_stats': [([], '', {}), *[([f'-by={b}', 'l'], '', files(('l', LOG))) for b in ('path', 'ip', 'status', 'method', 'agent', 'day', 'x')],
        (['-status=5', 'l'], '', files(('l', LOG))), (['-status=404', 'l'], '', files(('l', LOG))), (['-status=9', 'l'], '', files(('l', LOG))),
        (['-top=1', 'l', 'none', '-'], LOG, files(('l', LOG))), (['-top=0', 'l'], '', {}), (['-'], '', {})],
}


def shorten(value):
    text = repr(value)
    return text if len(text) < 1200 else text[:300] + ' ... ' + text[-900:]


def blank(result, patterns):
    for key in result.keys() & {'stdout', 'stderr', 'stdout and stderr together'}:
        for pattern, text in patterns:
            result[key] = re.sub(pattern, text, result[key])
    return result


def compare(cyber, name, case):
    args, stdin, tree = case
    base = name.split('/')[1]
    # The demos of the network examples (no arguments) listen on ports that the system picks.
    patterns = BLANKS.get(name.split('/')[0], []) + (PORTS if not args else [])
    old, new = (blank({**run(cyber, script, args, stdin, tree), **run(cyber, script, args, stdin, tree, merged=True)}, patterns)
                for script in (EXAMPLES / f'{base}.cy', EXAMPLES / f'{name}.cy'))
    diffs = [f'  {key}\n    original: {shorten(old[key])}\n    domain:   {shorten(new[key])}' for key in old if old[key] != new[key]]
    return f'{name} {args} stdin={stdin!r}\n' + '\n'.join(diffs) if diffs else None


def domain_test(cyber, script):
    p = subprocess.run([cyber, script], capture_output=True, timeout=50, text=True)
    return None if p.returncode == 0 else f'{script.relative_to(ROOT)}: exit code {p.returncode}\n{p.stdout}{p.stderr}'


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--cyber', default=str(ROOT / 'zig-out/bin/cyber'))
    ap.add_argument('filter', nargs='?', default='')
    opts = ap.parse_args()
    cyber = str(pathlib.Path(opts.cyber).resolve())

    listed = set(CASES)
    there = {f'{p.parent.name}/{p.stem}' for p in EXAMPLES.glob('*/*.cy') if p.stem != 'domain_test'}
    failures = [f'{name}: no cases, or no such file' for name in sorted(listed ^ there) if opts.filter in name]
    # A few at a time, so that the timed network demos are not slowed down.
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        jobs = [pool.submit(compare, cyber, name, case) for name in sorted(listed & there) if opts.filter in name for case in CASES[name]]
        jobs += [pool.submit(domain_test, cyber, p) for p in sorted(EXAMPLES.glob('*/domain_test.cy')) if opts.filter in str(p)]
        for job in jobs:
            if job.result():
                failures.append(job.result())
    if not jobs:
        failures.append(f'nothing matches `{opts.filter}`')
    print('\n'.join(failures + [f'{len(jobs)} checks, {len(failures)} failures']))
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
