#!/usr/bin/env python3
"""Checks that each domain example under `examples/<category>/` behaves like the original beside it.

Runs `examples/<name>.cy` and `examples/<category>/<name>.cy` with the same arguments and input, and compares the exit
code, stdout, stderr and, for the examples that change files, the tree that they leave. Then it runs the domain tests
(`examples/<category>/domain_test.cy`).

    src/tools/check_domain_examples.py [--cyber zig-out/bin/cyber] [filter]
"""
import argparse, concurrent.futures, os, pathlib, re, stat, subprocess, sys, tempfile, time

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXAMPLES = ROOT / 'examples'
# As the input of a case: stdin is a terminal where nobody types.
TERMINAL = None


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
        # The directory is also the home, so that an example finds its cache there and not the one of the user.
        env = {k: v for k, v in os.environ.items() if k != 'XDG_CACHE_HOME'} | {
            'HOME': str(cwd), 'LOCALAPPDATA': str(cwd / '.cache')}
        terminal = os.openpty() if stdin is TERMINAL else ()
        given = {'stdin': terminal[1]} if terminal else {'input': stdin.encode()}
        p = subprocess.run([cyber, script, *args], env=env, **given, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT if merged else subprocess.PIPE, cwd=cwd, timeout=50)
        for fd in terminal:
            os.close(fd)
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

FAMILY = """# Ann married twice.
Ann f
Bob m
Cid m
Dan m: Ann, Bob
Eve f: Ann, Cid
Fay f: Dan
Gus m: Eve
Hal m: Fay
Ida f: Hal
Joe m: Gus , ,
"""
SALES = files(('orders.csv', 'order,customer,amount,name\n1,c1,19.90,x\n2,c2,5.00,y\n3,c1,0.10,z\n4,,1,w\n5,c9,-7.255,v\n6,c2,,u\n'),
              ('customers.csv', 'id,name,country\nc1,Ada,UK\nc2,"Hopper, Inc.",US\nc2,Second,FR\n,Nobody,XX\n'),
              ('big.csv', 'k,n\na,9223372036854775807\na,1\n'), ('places.csv', 'k,n\na,0.1234567890123456789\n'), ('empty.csv', ''),
              ('uneven.csv', 'id,b\n1,2\n3\n'), ('broken.csv', 'id\n"x\n'), ('same.csv', 'order,order,customer\n1,2,c1\n'))
TABLES = files(('a.csv', 'n,t,z\n1,x,007\n,true,1.50\n-2.5,"a,b",\n'), ('twice.csv', 'a,a\n1,2\n'), ('uneven.csv', 'a,b\n1\n'),
               ('broken.csv', 'a\n"x\n'), ('empty.csv', ''), ('head.csv', 'a,b\n'), ('a.tsv', 'a\tb\n1\t2\n'),
               ('a.json', '[{"a": {"b": 1, "c": {}}, "l": [1, "x"]}, {"a": null, "d": "é"}]'), ('one.json', '{"a": 1}'),
               ('clash.json', '[{"a": {"b": 1}, "a.b": 2}]'), ('number.json', '3'), ('mixed.json', '[{"a": 1}, 2]'),
               ('bad.json', '[{"a": }]'), ('none.json', '[]'), ('a.jsonl', '{"a": 1}\n\n{"b": 2}\n'), ('bad.jsonl', '{"a": 1}\n{"b"\n'),
               ('a.toon', 'a: 1\nb: x\n'), ('bad.toon', 'a[2]: 1\n'), ('a.xml', '<a/>'))
NUMBERS = files(('n.csv', 'g,x,한글,t\nb,1,10,x\na,2.5,,y\nb,-3e20,1_000,z\na,4, 7 ,\n"c\nd",0.0001,8,w\n'), ('n.tsv', 'a\tb\n1\tx\n2\ty\n'),
                ('same.csv', 'x\n5\n5\n5\n'), ('empty.csv', ''), ('head.csv', 'a,b\n'), ('uneven.csv', 'a,b\n1,2\n3\n'),
                ('broken.csv', 'a\n"x\n'), ('text.csv', 'a\nx\n'), ('odd.csv', 'a\n1\ninf\nnan\n0x10\n1e151\n-0.0\n'))
CHECKED = """extra_columns = %s
[[columns]]
name = "id"
kind = "int"
required = true
unique = true
min = 1
max = 9.0
[[columns]]
name = "x"
kind = "float"
min = -1.5
[[columns]]
name = "ok"
kind = "bool"
one_of = ["true"]
[[columns]]
name = "day"
kind = "date"
pattern = '^2026'
[[columns]]
name = "note"
max_len = 3
pattern = '^[a-z한글]*$'
one_of = ["abc", "한글", "ABC", "abcd"]
"""
CELLS = files(
    ('s.toml', CHECKED % 'false'), ('extra.toml', CHECKED % 'true'), ('note.toml', '[[columns]]\nname = "note"\nrequired = true\n'),
    ('good.csv', 'id,x,ok,day,note\n1,0.5,true,2026-12-26,abc\n\n2,,,,\n'),
    ('bad.csv', 'id,x,ok,day,note\n0,-2,false,2025-01-01,ABC\n10,inf,yes,2026-02-30,abcd\nx,y,true,2026-01-01,"a\nb"\n1,1\n5,1,,,\n5,2,,,zz\n,,,,\n'),
    ('head.csv', 'id,,x,x,more\n1,2,3,4,5\n'), ('empty.csv', ''), ('broken.csv', 'id\n"x\n'),
    ('note.csv', '\n\nnote\na\n\n""\nb\n\n'))


def schema(*lines):
    """A run of `csv_check` with a schema that has a mistake."""
    return (['s.toml', 'good.csv'], '', {**CELLS, **files(('s.toml', '\n'.join(lines) + '\n'))})


def column(*lines):
    return schema('[[columns]]', 'name = "a"', *lines)


# The cache of `ip_country` at the places that macOS and Linux have for it, fresh so that nothing is downloaded.
RANGES = """1.0.16.0 1.0.31.255 JP east
1.0.32.0 1.0.63.255 JP west
193.0.0.0 193.0.11.255 NL west
not a range
2001:db8:: 2001:db8:ffff:ffff:ffff:ffff:ffff:ffff AU east"""
CACHE = files(*((f'{d}/cyber-ip-country/ranges.txt', RANGES) for d in ('Library/Caches', '.cache')), mtime=int(time.time()) - 3600)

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
    'network/ip_country': [([], '', {}), (['1.0.40.1', '1.0.15.255', '1.0.16.0', '1.0.63.255', '1.0.64.0'], '', CACHE),
        (['193.0.0.1', '2001:db8::1'], '', CACHE), (['10.1.2.3', '::1', 'fe80::1', '172.32.0.1', '255.255.255.255'], '', CACHE),
        (['localhost', 'no such host'], '', CACHE)],
    'records/family_tree': [([], '', {}), (['Ivy', 'Rose', 'Rose', 'Ivy', 'Sam', 'Leo'], '', {}), (['Ivy'], '', {}),
        (['Ivy', 'Zoe', 'Zoe', 'Yan', 'Ivy', 'Ivy', 'Zoe', 'Zoe'], '', {}), (['-tree=none', 'a', 'b'], '', {}),
        *[([f'-tree=f', *(n for a in names for b in names for n in (a, b))], '', files(('f', FAMILY)))
          for names in (('Ann', 'Bob', 'Cid', 'Dan', 'Eve'), ('Fay', 'Gus', 'Hal', 'Ida', 'Joe'), ('Ann', 'Eve', 'Ida', 'Joe'))],
        *[(['-tree=f', 'A', 'A'], '', files(('f', text))) for text in (
            'A', 'A x', 'A m: B: C', 'A m\nA f', '\n# c\nA m: B', 'B f\nA m: B, B', 'B f\nC m\nD m\nA m: B, C, D', 'A m: A', '',
            'A m:', 'B f\nA m: B, B, Z')]],
    'data/table_join': [([], '', {}), *[(a, '', SALES) for a in (
        ['-on=customer:id', 'orders.csv', 'customers.csv'], ['-on=customer:id', '-left', 'orders.csv', 'customers.csv'],
        ['-on=customer:id', '-left', '-by=country,customer', '-sum=amount,order', 'orders.csv', 'customers.csv'],
        ['-on=customer:id', '-by=country', 'orders.csv', 'customers.csv'], ['-on=customer', 'orders.csv', 'orders.csv'],
        ['-on=customer', 'orders.csv', 'same.csv'], ['-on=customer:id', '-by=country', '-sum=name', 'orders.csv', 'customers.csv'],
        ['-on=k', '-by=k', '-sum=n', 'big.csv', 'big.csv'], ['-on=k', '-by=k', '-sum=n', 'places.csv', 'places.csv'],
        ['-on=x', 'orders.csv', 'customers.csv'], ['-on=customer:x', 'orders.csv', 'customers.csv'],
        ['-on=customer:id', '-by=x', 'orders.csv', 'customers.csv'], ['-on=customer:id', '-by=country', '-sum=x', 'orders.csv', 'customers.csv'],
        ['-on=customer:id', '-sum=amount', 'orders.csv', 'customers.csv'], ['orders.csv', 'customers.csv'], ['-on=id', 'orders.csv'],
        ['-on=id', 'none.csv', 'empty.csv'], ['-on=id', 'empty.csv', 'none.csv'], ['-on=id', 'uneven.csv', 'none.csv'],
        ['-on=id', 'broken.csv', 'none.csv'], ['-on=customer:id', 'orders.csv', 'uneven.csv'])]],
    'data/table_convert': [([], '', {}), (['-from=json', '-to=csv'], '[{"a": {"b": 1}}]', {}), (['-from=csv'], 'a\n1\n', {}),
        *[([f'-to={to}', name], '', TABLES) for to in ('csv', 'tsv', 'json', 'jsonl', 'toon')
          for name in ('a.csv', 'a.json', 'a.jsonl', 'head.csv', 'none.json')],
        *[(a, '', TABLES) for a in (
            ['-text', 'a.csv'], ['-cols=t,n', 'a.csv'], ['-cols=t,q', 'a.csv'], ['-cols=a.b,d', 'a.json'], ['-to=csv', 'clash.json'],
            ['clash.json'], ['twice.csv'], ['uneven.csv'], ['broken.csv'], ['empty.csv'], ['a.tsv'], ['one.json'], ['number.json'],
            ['mixed.json'], ['bad.json'], ['bad.jsonl'], ['a.toon'], ['bad.toon'], ['a.xml'], ['-from=ndjson', 'a.jsonl'], ['-to=xml', 'a.csv'],
            ['none.csv'], ['a.csv', 'a.tsv'])]],
    'data/csv_check': [([], '', {}), (['-json'], '', {}), (['-max=2'], '', {}), (['-max=x'], '', {}), (['-max=-1'], '', {}),
        *[(a, '', CELLS) for a in (
            ['s.toml', 'good.csv'], ['s.toml', 'bad.csv'], ['-json', 's.toml', 'bad.csv'], ['-max=3', 's.toml', 'bad.csv'], ['-max=0', '-json', 's.toml', 'bad.csv'],
            ['s.toml', 'head.csv'], ['extra.toml', 'head.csv'], ['s.toml', 'empty.csv'], ['s.toml', 'broken.csv'], ['note.toml', 'note.csv'],
            ['note.toml', 'empty.csv'], ['s.toml'], ['none.toml', 'good.csv'], ['s.toml', 'none.csv'])],
        # `pattern` and `one_of` on a number, after its bounds.
        *[(['s.toml', 'n.csv'], '', files(('n.csv', 'a\n1\n7\n20\n300\nx\n1.5\n\n'), ('s.toml', '\n'.join(
            ('[[columns]]', 'name = "a"', f'kind = "{kind}"', 'max = 100', *rules)) + '\n')))
          for kind in ('int', 'float') for rules in (
              ('one_of = ["1", "20"]',), ("pattern = '^[0-9]$'",), ('one_of = ["1", "20"]', "pattern = '^[0-9]$'"))],
        schema('columns = 3'), schema('x = ['), schema('extra_columns = true'), schema('a = 1', '[[columns]]', 'name = "a"', 'kinds = "int"'),
        schema('[[columns]]', 'name = ""'), column('[[columns]]', 'name = "a"'), column('kind = "text"'), column('min = 1'), column('kind = "date"', 'max = 1'),
        column('kind = "float"', 'min = inf'), column('kind = "int"', 'min = 0.5'), column('kind = "int"', 'max = 9007199254740992.0'),
        column('kind = "int"', 'min = 2', 'max = 1'), column('kind = "int"', 'max_len = 1'), column('max_len = -1'), column("pattern = '('")],
    'data/col_stats': [([], TERMINAL, {}), (['-tsv'], 'a\tb\n1\tx\n', {}), ([], 'a\n3\n1\n2\n', {}), ([], '', {}),
        *[(a, '', NUMBERS) for a in (
            ['n.csv'], ['-cols=x,한글,t', 'n.csv'], ['-cols=x, 한글', '-by=g', 'n.csv'], ['-cols=t', 'n.csv'], ['-hist=x', 'n.csv'], ['-hist=x', '-bins=3', 'n.csv'],
            ['-hist=한글', '-bins=1000', 'n.csv'], ['-hist=x', '-bins=0', 'n.csv'], ['-hist=x', '-bins=1001', 'n.csv'], ['-hist=x', '-bins=q', 'n.csv'],
            ['-hist=t', '-bins=q', 'n.csv'], ['-hist=q', 'n.csv'], ['-hist=x', '-by=g', 'n.csv'], ['-bins=2', 'n.csv'], ['-by=q', 'n.csv'], ['-cols=q', 'n.csv'],
            ['n.tsv'], ['same.csv'], ['-hist=x', 'same.csv'], ['empty.csv'], ['head.csv'], ['-cols=a', 'head.csv'], ['-cols=a', '-by=b', 'head.csv'],
            ['uneven.csv'], ['broken.csv'], ['text.csv'], ['-cols=a', 'odd.csv'], ['none.csv'], ['n.csv', 'n.tsv'])]],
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
