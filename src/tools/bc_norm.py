#!/usr/bin/env python3
"""Normalized bytecode dump: compares the code that two compiler builds generate.

`cyber compile FILE` prints every function's instructions with pcs, register numbers, jump targets, function ids
and addresses. Two code generators that emit the same code can still differ in those (the tree IR generator and
the MIR one, `docs/specs/2026-12-14-mid-ir-plan.md` step 0). This tool rewrites them so the structure stays:

- a function is keyed by its printed name and, when names repeat (`fn lambda`, overloads), its occurrence:
  `fn lambda#2`. The main block is `--start`.
- registers are renumbered per function in order of first use (`%0`, `%1`, ...), so two functions that use the
  same registers the same way compare equal, and a wrong register still shows.
- a jump target is the index of the instruction in the function (`@12`), or `@?` outside it.
- the function id after a call and the function header `.nop32` are dropped.
- a constant above 2^32 (an address or a hash) is `N`.

Not seen: operands that the dump does not print (`mov_n`, `const_32`, `fn_vm`, `imod`, `i2f`: the `else` of
`bytecode.write_inst`). Compare dumps of the same optimize mode: a debug build adds `.nops` and `.trap`.

  bc_norm.py norm DUMP            print the normalized dump, functions sorted by key
  bc_norm.py count DUMP           print `instructions key` per function
  bc_norm.py diff OLD NEW         per function instruction count change of the functions that differ, then totals

DUMP is the output of `cyber compile FILE` (stdout and stderr), or `-` for stdin.
"""

import re
import sys

PC_RE = re.compile(r'^(\d+):(\d+) (.*)$')
FUNC_RE = re.compile(r'^--\d+ `(fn .*)`$')
CHUNK_RE = re.compile(r'^--chunk\d+ ')
AGG_RE = re.compile(r'^chunk\d+ .*:$')
REG_RE = re.compile(r'%(\d+)')
JUMP_RE = re.compile(r'@(\d+)')
NUM_RE = re.compile(r'\b\d{10,}\b')
# The function id after a call.
CALL_ID_RE = re.compile(r'^(\.call\w*: .*\)) \d+$')


def read(path):
    text = sys.stdin.read() if path == '-' else open(path, encoding='utf-8', errors='replace').read()
    return text.split('\n')


class Func:
    def __init__(self):
        # (pc, text)
        self.insts = []


def parse(lines):
    """Returns {key: [inst, ...]} with normalized instructions."""
    funcs = {}
    seen = {}
    cur = None
    in_code = False

    def start(name):
        n = seen.get(name, 0) + 1
        seen[name] = n
        key = name if n == 1 else f'{name}#{n}'
        f = Func()
        funcs[key] = f
        return f

    for i, line in enumerate(lines):
        if line == 'Bytecode:':
            in_code = True
            continue
        if not in_code:
            continue
        if CHUNK_RE.match(line):
            cur = None
            continue
        m = FUNC_RE.match(line)
        if m:
            cur = start(m.group(1))
            continue
        if line == '--start':
            cur = start('--start')
            continue
        m = PC_RE.match(line)
        if m:
            text = m.group(3)
            if text == '.nop32: ':
                # The header of the next function (`genFuncBlock`), before its marker.
                continue
            if cur is None:
                cur = start('--preamble')
            cur.insts.append((int(m.group(2)), text))
            continue
        if AGG_RE.match(line) and i + 1 < len(lines) and lines[i + 1].startswith('  syms:'):
            # The aggregate info after the code.
            break
        if cur is not None and cur.insts:
            # A string constant that spans lines.
            pc, text = cur.insts[-1]
            cur.insts[-1] = (pc, text + '\\n' + line)
    return {key: normalize(f) for key, f in funcs.items()}


def normalize(func):
    index_of_pc = {pc: i for i, (pc, _) in enumerate(func.insts)}
    regs = {}

    def reg(m):
        r = m.group(1)
        if r not in regs:
            regs[r] = len(regs)
        return f'%{regs[r]}'

    def jump(m):
        i = index_of_pc.get(int(m.group(1)))
        return '@?' if i is None else f'@{i}'

    out = []
    for _, inst in func.insts:
        m = CALL_ID_RE.match(inst)
        if m:
            inst = m.group(1)
        inst = REG_RE.sub(reg, inst)
        inst = JUMP_RE.sub(jump, inst)
        inst = NUM_RE.sub(lambda m: 'N' if int(m.group(0)) > 2**32 else m.group(0), inst)
        out.append(inst)
    return out


def cmd_norm(path):
    funcs = parse(read(path))
    for key in sorted(funcs):
        print(key)
        for inst in funcs[key]:
            print('  ' + inst)


def cmd_count(path):
    funcs = parse(read(path))
    for key in sorted(funcs):
        print(len(funcs[key]), key)


def cmd_diff(old_path, new_path):
    old = parse(read(old_path))
    new = parse(read(new_path))
    rows = []
    for key in sorted(set(old) | set(new)):
        if old.get(key) == new.get(key):
            continue
        a = len(old.get(key, []))
        b = len(new.get(key, []))
        if key not in new:
            tag = 'only old'
        elif key not in old:
            tag = 'only new'
        else:
            tag = f'{b - a:+d}'
        rows.append((abs(b - a), tag, a, b, key))
    rows.sort(key=lambda r: (-r[0], r[4]))
    for _, tag, a, b, key in rows:
        print(f'{tag:>9} {a:6} {b:6}  {key}')
    ta = sum(len(x) for x in old.values())
    tb = sum(len(x) for x in new.values())
    print(f'functions: {len(old)} -> {len(new)}, changed {len(rows)}; instructions: {ta} -> {tb} ({tb - ta:+d})')


def main(argv):
    if len(argv) == 3 and argv[1] == 'norm':
        cmd_norm(argv[2])
    elif len(argv) == 3 and argv[1] == 'count':
        cmd_count(argv[2])
    elif len(argv) == 4 and argv[1] == 'diff':
        cmd_diff(argv[2], argv[3])
    else:
        sys.stderr.write(__doc__)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
