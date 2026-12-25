#!/usr/bin/env python3
"""The order of completion lists: generates the use counts and measures the order that `cyber-lsp` gives.

  lsp_rank.py gen [-o FILE] [--skip K/N]   write `src/lsp/rank_uses.zig`: how often the names of the builtins, the
                                           standard modules and their members are used in `examples/` (and in
                                           `src/std/`, for those that the examples use equally often)
  lsp_rank.py measure [--lsp BIN] [--only K/N] [--json FILE]
                                           remove all but the first letter of names in `examples/`, ask the server for a
                                           completion there and print how often the name is first in the order it gives

The counts come from the files that `measure` reads. For a fair number, build the server with the counts of the other
files and measure those that were left out:

  lsp_rank.py gen --skip 0/2 && zig build lsp && lsp_rank.py measure --only 0/2

`K/N` is every Nth example from the Kth on. Measure with a ReleaseSafe server: a Debug one takes minutes. Run `gen` again without it afterwards, and after `core.cy` or a standard
module gained names that scripts use (docs/decisions/project_flix_seven_questions.md, 2.3).
"""

import argparse
import collections
import concurrent.futures
import glob
import json
import os
import random
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
EXAMPLES = sorted(glob.glob(f'{ROOT}/examples/*.cy'))
CORE = sorted(glob.glob(f'{ROOT}/src/builtins/*.cy'))
# The platform files bind C functions. Their names say nothing about scripts.
STD = sorted(f for f in glob.glob(f'{ROOT}/src/std/*.cy') if os.path.basename(f).count('.') == 1 and 'libc' not in f)

KEYWORDS = set(re.findall(r'\.\{ "(\w+)", \.\w+_k \}', open(f'{ROOT}/src/tokenizer.zig').read())) | {'self'}
TOKEN_RE = re.compile(
    r"--[^\n]*|'''.*?'''|\"\"\".*?\"\"\"|'(?:\\.|[^'\\\n])*'|\"(?:\\.|[^\"\\\n])*\"|`[^`]*`"
    r"|[A-Za-z_]\w*|\d[\w.]*|->|:=|==|::|\s+|.", re.S)
NAME_RE = re.compile(r'[A-Za-z_]\w*')


def tokens(text):
    return [(m.start(), m.group()) for m in TOKEN_RE.finditer(text)]


def place(toks, i):
    """What the name at `toks[i]` is: `type`, `value`, `stmt`, `member`, or None where a name is declared."""
    j = i - 1
    gap = False
    while j >= 0 and toks[j][1].isspace() and '\n' not in toks[j][1]:
        j -= 1
        gap = True
    if j < 0 or '\n' in toks[j][1]:
        return 'stmt'
    prev = toks[j][1]
    if prev == '.':
        return 'member'
    if prev == '->' or prev in '^?' or (prev == ']' and not gap):
        return 'type'
    if prev == '&' and toks[j - 1][1] in '([ ':
        return None
    if NAME_RE.match(prev) and prev not in KEYWORDS:
        return 'type'
    if prev in ('fn', 'type', 'use', 'for', '|', 'trait', 'const', 'global', 'var', '::', '['):
        return None
    return 'value'


def names(text):
    """The uses of names as (offset, name, place)."""
    toks = tokens(text)
    out = []
    for i, (pos, word) in enumerate(toks):
        if not NAME_RE.fullmatch(word) or word in KEYWORDS:
            continue
        where = place(toks, i)
        if where is None:
            continue
        rest = text[pos + len(word):pos + len(word) + 4].lstrip(' ')
        # `x := ` and `x = ` declare or assign.
        if rest.startswith(':=') or (rest.startswith('=') and not rest.startswith('==')):
            continue
        # The key of an initializer (`{x: 1}`) is not a use.
        if rest.startswith(':') and not rest.startswith('::'):
            k = i - 1
            while k >= 0 and (toks[k][1].isspace() or toks[k][1].startswith('--')):
                k -= 1
            if k >= 0 and toks[k][1] in ('{', ','):
                continue
        out.append((pos, word, where))
    return out


def part(spec):
    if not spec:
        return set()
    k, n = map(int, spec.split('/'))
    return set(EXAMPLES[k::n])


# ------------------------------------------------------------------------------------------------------------- gen

DECL_RE = re.compile(r'^(?:-?)(?:fn|type|const|global|trait) (\w+)\b(?!(?:\[[^\]]*\])?::)', re.M)
MEMBER_RE = re.compile(r'^\s*fn (?:\([^)]*\) |\w+(?:\[[^\]]*\])?::)(\w+)', re.M)


def declared(files):
    top, members = set(), set()
    for f in files:
        text = open(f, encoding='utf-8').read()
        top.update(DECL_RE.findall(text))
        members.update(MEMBER_RE.findall(text))
    return top, members


STEP = 16


def gen(args):
    core_top, core_members = declared([f'{ROOT}/src/builtins/core.cy'])
    std_top, std_members = declared([f for f in CORE + STD if not f.endswith('/core.cy')])
    modules = {os.path.basename(f)[:-3] for f in CORE + STD}
    global_names = core_top | modules
    member_names = core_members | std_top | std_members

    skip = part(args.skip)
    def count(files):
        found = {'names': collections.Counter(), 'members': collections.Counter()}
        for f in files:
            for _, word, where in names(open(f, encoding='utf-8').read()):
                if where == 'member':
                    if word in member_names:
                        found['members'][word] += 1
                elif word in global_names:
                    found['names'][word] += 1
        return found

    # The examples are what scripts look like. The standard modules are not (`pos` and `peek` of their parsers lead
    # there), so they only order the names that the examples use equally often.
    scripts, std = count([f for f in EXAMPLES if f not in skip]), count(STD)
    weights = {key: {word: STEP * scripts[key][word] + min(std[key][word], STEP - 1)
                     for word in set(scripts[key]) | set(std[key])} for key in scripts}

    lines = [
        '//! How often a name is used in scripts. `rank.zig` orders completions by it.',
        '//! Generated by `src/tools/lsp_rank.py gen`. Do not edit.',
        '',
        '/// A weight is this much for each use in `examples/`, plus the uses in the standard modules up to one less.',
        f'pub const step = {STEP};',
        '',
        'const Uses = struct { []const u8, u16 };',
    ]
    docs = {
        'names': '/// Builtins and standard modules.',
        'members': '/// Methods and functions of the builtin types and the standard modules, by name alone.',
    }
    for key, table in weights.items():
        lines += ['', docs[key], f'pub const {key} = [_]Uses{{']
        for word, n in sorted(table.items(), key=lambda e: (-e[1], e[0])):
            lines.append(f'    .{{ "{word}", {min(n, 65535)} }},')
        lines.append('};')
    out = args.o or f'{ROOT}/src/lsp/rank_uses.zig'
    with open(out, 'w', encoding='utf-8') as f:
        f.write('\n'.join(lines) + '\n')


# --------------------------------------------------------------------------------------------------------- measure

class Server:
    def __init__(self, path):
        self.proc = subprocess.Popen([path], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        self.id = 0
        self.request('initialize', {'processId': None, 'rootUri': None, 'capabilities': {}})
        self.send({'method': 'initialized', 'params': {}})

    def send(self, msg):
        body = json.dumps({'jsonrpc': '2.0', **msg}).encode()
        self.proc.stdin.write(b'Content-Length: %d\r\n\r\n' % len(body) + body)
        self.proc.stdin.flush()

    def request(self, method, params):
        self.id += 1
        self.send({'id': self.id, 'method': method, 'params': params})
        while True:
            size = 0
            while True:
                line = self.proc.stdout.readline()
                if not line:
                    raise EOFError('the server ended')
                line = line.strip()
                if not line:
                    break
                if line.lower().startswith(b'content-length'):
                    size = int(line.split(b':')[1])
            msg = json.loads(self.proc.stdout.read(size))
            if msg.get('id') == self.id:
                return msg.get('result')

    def complete(self, uri, text, offset):
        self.send({'method': 'textDocument/didOpen', 'params': {'textDocument': {
            'uri': uri, 'languageId': 'cyber', 'version': self.id + 1, 'text': text}}})
        start = text.rfind('\n', 0, offset) + 1
        pos = {'line': text.count('\n', 0, offset), 'character': len(text[start:offset].encode('utf-16-le')) // 2}
        res = self.request('textDocument/completion', {'textDocument': {'uri': uri}, 'position': pos})
        return (res or {}).get('items', [])


# How many names of a file are asked for, by place.
SAMPLE = (('type', 6), ('value', 7), ('stmt', 3), ('member', 6))


def ask(job):
    path, lsp = job
    text = open(path, encoding='utf-8').read()
    rnd = random.Random(7)
    by_place = collections.defaultdict(list)
    for use in names(text):
        if len(use[1]) > 1:
            by_place[use[2]].append(use)
    server = Server(lsp)
    out = []
    for where, n in SAMPLE:
        for pos, word, _ in rnd.sample(by_place[where], min(n, len(by_place[where]))):
            cut = text[:pos] + word[0] + text[pos + len(word):]
            items = server.complete(f'file://{path}', cut, pos + 1)
            out.append((os.path.basename(path), where, word, items))
    server.proc.kill()
    server.proc.wait()
    return out


def measure(args):
    lsp = os.path.abspath(args.lsp or f'{ROOT}/zig-out/bin/cyber-lsp')
    only = part(args.only)
    files = [f for f in EXAMPLES if not only or f in only]
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        asked = [use for res in pool.map(ask, [(f, lsp) for f in files]) for use in res]
    if args.json:
        json.dump(asked, open(args.json, 'w'))

    ranks = collections.defaultdict(list)
    missing = 0
    for _, where, word, items in asked:
        # The client keeps the names that match what is typed and orders them by `sortText`, or by the label without it.
        kept = [i for i in items if i['label'][:1].lower() == word[0].lower()]
        kept.sort(key=lambda i: (i.get('sortText', i['label']), i['label']))
        labels = [i['label'] for i in kept]
        if word not in labels:
            missing += 1
            continue
        ranks[where].append(labels.index(word) + 1)
        ranks['all'].append(labels.index(word) + 1)
    print(f'{len(asked)} names asked, {missing} not in the list')
    print(f'{"place":8} {"n":>5} {"first":>6} {"top 3":>6} {"top 5":>6}')
    for where in ('type', 'value', 'stmt', 'member', 'all'):
        r = ranks[where]
        if r:
            share = [100 * sum(i <= k for i in r) / len(r) for k in (1, 3, 5)]
            print(f'{where:8} {len(r):5} ' + ' '.join(f'{s:5.0f}%' for s in share))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='cmd', required=True)
    p = sub.add_parser('gen')
    p.add_argument('-o')
    p.add_argument('--skip')
    p.set_defaults(run=gen)
    p = sub.add_parser('measure')
    p.add_argument('--lsp')
    p.add_argument('--only')
    p.add_argument('--json')
    p.set_defaults(run=measure)
    args = parser.parse_args()
    args.run(args)


if __name__ == '__main__':
    sys.exit(main())
