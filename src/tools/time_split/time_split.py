#!/usr/bin/env python3
"""Splits the time of a script into compiling, bytecode, allocation, native library code and I/O.

    zig build cli -Doptimize=ReleaseSafe -Dstrip=false -p /tmp/cyber-prof
    src/tools/time_split/time_split.py /tmp/cyber-prof/bin/cyber src/test/bench/text/lines.cy < /dev/null
    src/tools/time_split/time_split.py -v /tmp/cyber-prof/bin/cyber examples/word_count.cy docs/docs.md < /dev/null

It needs macOS on arm64, and a build with symbols from the current src/. The script reads the stdin of this command,
which is read to its end first, and writes to a temporary file. Only the main thread counts, by the wall clock: a script
that waits for its threads shows as `io`.

The first line has the samples of one run (about 0.13 ms each), with the share of compiling and of starting and ending.
The second splits the rest, the time that the script runs:
- bytecode: the interpreter loop, with the reference counts that its instructions change
- vm: functions in Zig that an instruction needs, such as a trait call, and growing the stack
- alloc: allocation, and freeing an object
- fill: `memset`. ReleaseSafe fills memory at allocation and at free
- native: library functions in Zig. Binding the C functions of a module counts as starting
- io: system calls for files, processes and the terminal, with the time that they wait
The third splits the bytecode by the kind of instruction. `-v` adds the functions and the opcodes with the most time.
"""

import bisect
import collections
import os
import platform
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
VM_C = os.path.join(HERE, "..", "..", "vm.c")

ALLOC = re.compile(
    r"^_?mi_|heap\.Heap\.|heap\.alloc|heap\.new_\w*buffer|heap\.\w*([aA]lloc|[fF]ree)|heap_value\.(release|destroy)"
    r"|core\.(alloc|new_buffer|freeObject)|\.zAlloc|mem_account|[aA]llocator\.(alloc|free|resize|remap|raw)"
)
COMPILE = re.compile(
    r"^(compiler|sema\w*|parser|tokenizer|codegen|mir\w*|bc_emit|bytecode|cte|ct_inline|template|sym|types|module|chunk"
    r"|ir|ast|inline_policy)\."
)
FILL = {"_platform_memset", "_platform_bzero", "memset", "__bzero"}
SYSCALL = re.compile(
    r"^_{0,2}(p?readv?|p?writev?|open|openat|close|f?l?stat|fstatat|wait4|poll|select|kevent|kevent64|nanosleep"
    r"|psynch_\w+|semwait_signal|ulock_wait2?|getdirentries(64)?|unlink|unlinkat|rename|renameatx?_np|mkdir|mkdirat"
    r"|rmdir|posix_spawn|pipe|dup2?|fcntl|access|getattrlist\w*|setattrlist\w*|lseek|ftruncate|utimensat|ioctl|accept"
    r"|connect|recv\w*|send\w*|socket)(_nocancel)?$"
)
KINDS = ["bytecode", "vm", "alloc", "fill", "native", "io"]

GROUPS = {
    "move": "MOV MOV_2 MOV_3 MOV_4 MOV_N CONST_64 CONST_STR CONST_16S CONST_16 CONST_32 True False ADDR ZEXT SEXT "
    "GLOBAL_ADDR FN_VM FN_HOST FN_UNION Cast CastAbstract Captured",
    "memory": "LOAD_8 LOAD_16 LOAD_32 LOAD_64 LOAD_2W LOAD_3W LOAD_4W LOAD_N STORE_8 STORE_16 STORE_32 STORE_64 "
    "STORE_2W STORE_3W STORE_4W STORE_N LOAD_8X LOAD_64X "
    "STORE_8X STORE_64X MEMSETZ UnwrapAddr UnwrapNZ STR_LEN STR_BYTE",
    "branch": "JUMP_F JUMP_T JUMP CMP_8 CMP CMP_STR STR_ORDER LNOT IsZero LT GT LE GE ULT ULE UGT UGE FEQ FLT FGT FLE FGE FEQ32 "
    "FLT32 FGT32 FLE32 FGE32 LOOP_T LOOP_F LOOP_INC_LT "
    # `J_x` and `LOOP_x`: a comparison with a jump.
    + " ".join(
        f"{jump}_{test}"
        for jump in ("J", "LOOP")
        for test in "LT LE ULT ULE EQ NE LT_K GE_K ULT_K UGE_K EQ_K NE_K EQ_8 NE_8 EQ_8K NE_8K FLT FLE FNLT FNLE FEQ "
        "FNE".split()
    ),
    "call": "CHK_STK CALL CALL_HOST CALL_TRAIT RET_0 RET RET_N CALL_PTR CALL_UNION RET_GEN RET_Y GEN_NEXT GEN_END "
    "FIBER_RESUME SUSPEND FIBER_END AWAIT",
    "refcount": "ReleaseOpt Release DTOR_STR DTOR_STR_L COPY_STR COPY_STR_L RetainNZ Retain ReleaseOnly FREE_OBJECT "
    "BORROW_MARK BORROW_MARK_DYN BORROW_END NEW Trait CLOSURE",
    "arithmetic": "FADD32 FSUB32 FMUL32 FDIV32 FMOD32 FNEG32 FADD FSUB FMUL FDIV FMOD FNEG AND And64 OR XOR NOT LSL "
    "LSR ASR Add AddI16 AddMulI16 Sub IMUL MUL IDIV DIV Pow IMOD MOD Neg AddOvf SubOvf MulOvf AddI16Ovf MulI16Ovf IDIV_K "
    "IMOD_K LSL_K LSR_K NegOvf F2I "
    "F32_2I I2F I2F32 U2F U2F32 FABS F32ABS",
}
GROUP_OF = {op: group for group, ops in GROUPS.items() for op in ops.split()}


def out(*cmd):
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        sys.exit(res.stderr.strip() or f"{cmd[0]} ended with {res.returncode}")
    return res.stdout


def sample(cyber, args, runs):
    """Returns the samples of all runs, each a list of functions with the innermost first."""
    with tempfile.TemporaryDirectory() as tmp:
        lib = os.path.join(tmp, "sampler.dylib")
        path = os.path.join(tmp, "samples")
        subprocess.run(["clang", "-O2", "-dynamiclib", "-o", lib, os.path.join(HERE, "sampler.c")], check=True)
        env = dict(os.environ, DYLD_INSERT_LIBRARIES=lib, SAMPLER_OUT=path)
        stdin = None if sys.stdin.isatty() else sys.stdin.buffer.read()
        for _ in range(runs):
            with open(os.path.join(tmp, "out"), "wb") as f:
                res = subprocess.run([cyber, *args], env=env, input=stdin, stdout=f, stderr=subprocess.PIPE)
            if res.returncode != 0:
                sys.stderr.write(res.stderr.decode(errors="replace"))
                sys.exit(f"{args[0]} ended with {res.returncode}")
            if b"sampler: " in res.stderr:
                sys.stderr.write("The run was too long for the sampler: the end of it is missing.\n")
        if not os.path.exists(path):
            sys.exit(f"No samples: cannot load the sampler into {cyber}.")
        with open(path) as f:
            return [line.rstrip("\n").rstrip(";").split(";") for line in f]


def classify(stack, readable):
    """Returns the kind of a sample and the functions that name it: the one that the VM calls, and the innermost."""
    names = [x for x in stack if x[0] not in "~+"]
    caller = next(x[1:] for x in stack if x[0] == "~")
    if caller not in ("?", "execBytecode") and caller not in names[:2]:
        # The innermost function has no frame of its own, so only the link register names its caller.
        names.insert(1, caller)
    leaf = names[0]
    if "execBytecode" in names:
        # A callback runs a second interpreter loop inside a native function. The innermost loop counts.
        inner = names[: names.index("execBytecode")]
    elif "~execBytecode" in stack[:3]:
        # A function without a frame of its own.
        inner = [leaf]
    elif any(x in ("thread.Thread.growStackAuto", "thread.Thread.handleExecResult") for x in names):
        return "vm", leaf, leaf
    else:
        return ("compile" if any(COMPILE.match(x) for x in names) else "start"), leaf, leaf
    if not inner:
        return "bytecode", leaf, leaf
    callee = readable(inner[-1])
    leaf = readable(leaf)
    if callee == "builtins.c.initBindLib":
        return "start", callee, leaf
    if leaf in FILL:
        return "fill", callee, leaf
    if ALLOC.search(callee) or any(ALLOC.search(x) for x in inner):
        return "alloc", callee, leaf
    if SYSCALL.match(leaf):
        return "io", callee, leaf
    if all(x.startswith(("vm.", "thread.")) for x in inner):
        return "vm", callee, leaf
    return "native", callee, leaf


class Symbols:
    def __init__(self, cyber):
        self.cyber = cyber
        self.addrs = {}
        for line in out("nm", cyber).splitlines():
            if m := re.match(r"([0-9a-f]{16}) \S (.+)", line):
                self.addrs[m[2].removeprefix("_")] = int(m[1], 16)
        self.names = {}

    def readable(self, name):
        """The functions of `core` are instances of one wrapper. Returns the function that is inlined in it."""
        if "genFunc" not in name or name not in self.addrs:
            return name
        if name not in self.names:
            start = self.addrs[name]
            text = out("atos", "-i", "-o", self.cyber, *(hex(start + 4 * k) for k in range(60)))
            found = re.findall(r"^((?:builtins|std)\.\S+) \(in ", text, re.M)
            found = collections.Counter(x for x in found if "genFunc" not in x)
            self.names[name] = found.most_common(1)[0][0] if found else name
        return self.names[name]

    def handlers(self):
        """Returns the opcode of every instruction address of `execBytecode`."""
        starts, ops = [], []
        with open(VM_C) as f:
            for number, line in enumerate(f, 1):
                if m := re.match(r"\s*CASE\((\w+)\)", line):
                    starts.append(number)
                    ops.append(m[1])
        code = []
        inside = False
        for line in out("otool", "-tV", self.cyber).splitlines():
            if m := re.match(r"([0-9a-f]{16})\t(\S+)(?:.*\b0x([0-9a-f]+)$)?", line):
                if inside:
                    code.append((int(m[1], 16), m[2], int(m[3], 16) if m[3] else 0))
            else:
                inside = line == "_execBytecode:"
        lines = out("atos", "-o", self.cyber, *(hex(addr) for addr, _, _ in code)).splitlines()
        res, block, shared = {}, [], []
        for (addr, ins, _), line in zip(code, lines, strict=True):
            m = re.search(r"\(vm\.c:(\d+)\)", line)
            k = bisect.bisect_right(starts, int(m[1])) - 1 if m else -1
            block.append((addr, ops[k] if k >= 0 else None))
            if ins in ("br", "b", "ret"):
                # The jump to the next instruction has no line. It belongs to the handler before it.
                op = next((x for _, x in block if x), "?")
                if op == "?":
                    shared.append({a for a, _ in block})
                for a, x in block:
                    op = x or op
                    res[a] = op
                block = []
        # Handlers can share their end, as `JUMP_F` and `JUMP_T` do. It counts as one of them if all are of one group.
        for addrs in shared:
            users = {res[addr] for addr, _, target in code if target in addrs and addr not in addrs}
            if users and len({GROUP_OF.get(op) for op in users}) == 1:
                res.update(dict.fromkeys(addrs, min(users)))
        return res


def share(counter, total):
    return " ".join(f"{k} {100 * v / max(total, 1):.0f}%" for k, v in counter.most_common())


def main():
    runs, verbose, args = 3, False, sys.argv[1:]
    while args and args[0].startswith("-"):
        opt = args.pop(0)
        if m := re.fullmatch(r"-runs=([1-9]\d*)", opt):
            runs = int(m[1])
        elif opt == "-v":
            verbose = True
        else:
            sys.exit(__doc__)
    if len(args) < 2:
        sys.exit(__doc__)
    if (platform.system(), platform.machine()) != ("Darwin", "arm64"):
        sys.exit("The sampler needs macOS on arm64.")
    cyber = args.pop(0)
    symbols = Symbols(cyber)
    # A stripped build still has `execBytecode`, but not the functions in Zig.
    if "execBytecode" not in symbols.addrs or not any(x.startswith("compiler.") for x in symbols.addrs):
        sys.exit(f"{cyber} has no symbols. Build it with -Dstrip=false.")

    kinds, funcs, offsets = collections.Counter(), collections.Counter(), collections.Counter()
    stacks = sample(cyber, args, runs)
    for stack in stacks:
        kind, callee, leaf = classify(stack, symbols.readable)
        kinds[kind] += 1
        if kind not in ("compile", "start", "bytecode"):
            funcs[f"{kind}: {callee}" + (f" <- {leaf}" if leaf != callee else "")] += 1
        if stack[0] == "execBytecode" and stack[1].startswith("+"):
            offsets[int(stack[1], 16)] += 1

    total = len(stacks)
    body = total - kinds["compile"] - kinds["start"]
    print(
        f"{args[0]}: {total / runs:.0f} samples a run, "
        f"compile {100 * kinds['compile'] / total:.0f}%, start and end {100 * kinds['start'] / total:.0f}%"
    )
    print("  body: " + " ".join(f"{k} {100 * kinds[k] / max(body, 1):.0f}%" for k in KINDS))
    handlers = symbols.handlers()
    ops, groups = collections.Counter(), collections.Counter()
    for offset, n in offsets.items():
        op = handlers.get(symbols.addrs["execBytecode"] + offset, "?")
        ops[op] += n
        groups[GROUP_OF.get(op, "other")] += n
    print("  bytecode: " + share(groups, sum(ops.values())))
    if verbose:
        for name, n in funcs.most_common(12):
            print(f"    {100 * n / max(body, 1):4.1f}% {name}")
        print("    " + share(collections.Counter(dict(ops.most_common(20))), sum(ops.values())))


if __name__ == "__main__":
    main()
