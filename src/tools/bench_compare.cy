#!cyber

-- Runs the benches of src/test/bench with Cyber, Python, Lua, LuaJIT and Node, and prints a Markdown table of the
-- times. Run it from the repository root with a ReleaseSafe build:
--   zig-out/bin/cyber src/tools/bench_compare.cy
--   zig-out/bin/cyber src/tools/bench_compare.cy -only=fib,json -runs=5
--   zig-out/bin/cyber src/tools/bench_compare.cy -cyber=/usr/local/bin/cyber -tsv=/tmp/samples.tsv
--
-- - `-runs=N`: the samples of each cell. 3 by default, which takes about a minute. Use 5 for numbers to publish.
-- - `-only=a,b`: only these benches, by the full name (`string/build`) or the part before the slash (`string`).
-- - `-cyber=path`: the Cyber to measure, `zig-out/bin/cyber` by default.
-- - `-tsv=path`: also writes every sample, with the slower of the two probes around it.
--
-- A cell is the fastest of its samples in milliseconds: the time of the first run of the bench body in a process, then
-- the fastest run in that process. The first is what a short script gets, and the second is what a JIT reaches once it
-- is warm. A bench that runs its body once has one number and does not count in the geometric means.
--
-- Another program can slow the whole machine down for minutes, so a short fixed loop (the probe) runs before and after
-- the samples of a bench. Samples with a slow probe are dropped and measured again, and a `*` marks a cell that has no
-- other samples. The probe cannot see a short disturbance, or a machine that is slow from the start to the end. So look
-- at the load first, use `-runs=5` or more for numbers to keep, and compare the fastest runs: the first runs vary more.
--
-- Two things differ between the languages. Lua measures the CPU time (`os.clock`) and the others the wall clock. Cyber
-- and Python free the memory of a run within its time, while Node and Lua leave it to a garbage collector.
--
-- The programs of a bench must print the same result in every language. Otherwise the script says which differ and
-- exits with 1. The table goes to stdout, and the progress to stderr.
use math
use os

type Bench:
    name str
    -- Mostly runs bytecode: `compute` counts in the geometric mean that the JIT plan has a goal for.
    compute bool = false

fn (&Bench) matches(name str) -> bool:
    return self.name == name or self.name.starts_with(name + '/')

const Benches = [_]Bench{
    {name: 'fib/fib', compute: true},
    {name: 'for/for', compute: true},
    {name: 'heap/heap', compute: true},
    {name: 'struct/particles', compute: true},
    {name: 'float/nbody', compute: true},
    {name: 'branch/collatz', compute: true},
    {name: 'trait/shapes', compute: true},
    {name: 'call/closure', compute: true},
    {name: 'fiber/fiber'},
    {name: 'text/lines'},
    {name: 'map/count'},
    {name: 'sort/records'},
    {name: 'json/roundtrip'},
    {name: 'regex/log'},
    {name: 'file/filter'},
    {name: 'string/build'},
    {name: 'string/append'},
    {name: 'string/index'},
    {name: 'string/index_rare'},
}

type Runtime:
    name    str
    cmd     []str
    ext     str
    version str = ''

type Sample:
    first float
    best  ?float
    probe float

type Output:
    first  float
    best   ?float
    result str

type Config:
    runs  int = 3
    only  []str = {}
    cyber str = 'zig-out/bin/cyber'
    tsv   str = ''

-- A probe this many times the fastest one means that the machine was slow. The clock of a laptop CPU moves the probe up
-- to 1.6 times without a change in the benches, and a busy machine makes both about twice as slow.
const MaxProbe float = 1.8

fn fail(msg str) -> never:
    eprint(msg)
    os.exit(2)

fn parse_args() -> Config:
    cfg := Config{}
    for os.args()[1..] |arg|:
        opt := arg.split_once('=') ?else fail('Expected an option such as `-runs=5`, found `%{arg}`.')
        switch opt.before:
            case '-runs':
                cfg.runs = int.parse(opt.after) !else 0
                if cfg.runs < 1:
                    fail('`-runs` needs a number above 0, found `%{opt.after}`.')
            case '-only': cfg.only = opt.after.split(',')
            case '-cyber': cfg.cyber = opt.after
            case '-tsv': cfg.tsv = opt.after
            else: fail('Unknown option `%{opt.before}`.')
    return cfg

-- The fastest of 30 runs of a fixed loop, in milliseconds. The clock of a CPU is low for some milliseconds after a
-- process ends, and a shorter probe would measure that.
fn probe() -> float:
    best := 1e9
    for 0..30:
        start := os.now() !else fail('The clock failed.')
        x := 1
        for 0..300000:
            x = x * 16807 % 2147483647
        end := os.now() !else fail('The clock failed.')
        if x != 0:
            best = min(best, float(end - start) / 1000000)
    return best

-- Runs one bench. Its output is `time: ms`, `best: ms` in the newer ones, and then the result.
fn run(cmd []str) -> Output:
    res := os.exec(cmd)
    if res.code != 0:
        fail('`%{cmd.join(' ')}` exited with %{res.code}:\n%{res.err}')
    var first ?float = none
    var best ?float = none
    result := []str{}
    for res.out.trim().lines() |line|:
        if line.starts_with('time: '):
            first = float.parse(line[6..].trim()) !else none
        else line.starts_with('best: '):
            best = float.parse(line[6..].trim()) !else none
        else:
            result += line
    return Output{
        first: first ?else fail('`%{cmd.join(' ')}` printed no `time: `.'),
        best: best,
        result: result.join('\n'),
    }

-- The first line that a program prints, `none` when it does not run or prints nothing. LuaJIT and Lua differ in the
-- stream that has the version.
fn first_line(cmd []str) -> ?str:
    res := os.cmd(cmd).run_status() !else return none
    if res.code != 0:
        return none
    lines := (res.out + res.err).trim().lines()
    return if (lines.len() > 0 and lines[0] != '') lines[0] else none

fn find_runtimes(cyber str) -> []Runtime:
    all := []Runtime{
        {name: 'Cyber', cmd: {cyber}, ext: 'cy'},
        {name: 'Python', cmd: {'python3'}, ext: 'py'},
        {name: 'Lua', cmd: {'lua'}, ext: 'lua'},
        {name: 'LuaJIT, JIT off', cmd: {'luajit', '-joff'}, ext: 'lua'},
        {name: 'LuaJIT', cmd: {'luajit'}, ext: 'lua'},
        {name: 'Node', cmd: {'node'}, ext: 'js'},
    }
    found := []Runtime{}
    for all |&&rt|:
        arg := switch rt.ext:
            case 'cy' => 'version'
            case 'lua' => '-v'
            else => '--version'
        version := first_line({rt.cmd[0], arg}) ?else:
            if rt.ext == 'cy':
                fail('Cannot run `%{cyber}`. Build it with `task build:release`.')
            eprint('Skipped %{rt.name}: cannot run `%{rt.cmd[0]}`.')
            continue
        rt.version = version
        found += rt.*
    return found

fn ms(x float) -> str:
    return if (x < 10) x.fmt({places: 2}) else x.fmt({places: 1})

type Row:
    bench Bench
    -- The samples of each runtime, by its index. Empty when the bench has no program in the language.
    samples [][]Sample

-- The samples that were measured while the machine was not slow.
fn (&Row) good(rt int, limit float) -> []Sample:
    res := []Sample{}
    for self.samples[rt] |s|:
        if s.probe <= limit:
            res += s
    return res

fn fastest(samples []Sample) -> Sample:
    res := samples[0]
    for samples[1..] |s|:
        res.first = min(res.first, s.first)
        if s.best |b|:
            res.best = min(res.best ?else b, b)
    return res

fn cell(s Sample) -> str:
    b := s.best ?else return ms(s.first)
    return '%{ms(s.first)} / %{ms(b)}'

fn print_table(rows &[]Row, runtimes &[]Runtime, limit float):
    names := []str{}
    for runtimes |rt|:
        names += rt.name
    print('| Bench | %{names.join(' | ')} |')
    print('| --- |%{' --- |'.repeat(names.len())}')

    -- The logarithms of Cyber's time over the time of each runtime, and their count, for the geometric means.
    first_logs := []float(names.len(), 0)
    best_logs := []float(names.len(), 0)
    counts := []int(names.len(), 0)
    for rows |&row|:
        cy := fastest_or_none(row, 0, limit).?
        cells := []str{}
        for 0..names.len() |i|:
            s := fastest_or_none(row, i, limit) ?else:
                cells += '-'
                continue
            cells += if (row.good(i, limit).len() == 0) '%{cell(s)} *' else cell(s)
            if !row.bench.compute:
                continue
            cy_best := cy.best ?else continue
            best := s.best ?else continue
            first_logs[i] += math.ln(cy.first / s.first)
            best_logs[i] += math.ln(cy_best / best)
            counts[i] += 1
        print('| `%{row.bench.name}` | %{cells.join(' | ')} |')

    compared := 0
    for counts[1..] |n|:
        compared += n
    if compared > 0:
        print('\nThe time of Cyber over the time of each, the geometric mean of the compute benches:\n')
        for names |i, name|:
            if i > 0 and counts[i] > 0:
                n := float(counts[i])
                f := math.exp(first_logs[i] / n)
                b := math.exp(best_logs[i] / n)
                ratios := 'first run %{f.fmt({places: 2})}, fastest run %{b.fmt({places: 2})}'
                print('- %{name}: %{ratios} (%{counts[i]} benches)')

    print('')
    for runtimes |rt|:
        print('- %{rt.name}: %{rt.version}')

fn fastest_or_none(row &Row, rt int, limit float) -> ?Sample:
    if row.samples[rt].len() == 0:
        return none
    samples := row.good(rt, limit)
    if samples.len() == 0:
        samples = row.samples[rt]
    return fastest(samples)

fn write_tsv(path str, text str):
    os.write_file(path, text) !else |err|:
        fail('Cannot write `%{path}`: %{err}.')

fn to_tsv(rows &[]Row, runtimes &[]Runtime) -> str:
    lines := []str{'bench\truntime\tfirst_ms\tbest_ms\tprobe_ms'}
    for rows |&row|:
        for runtimes |i, rt|:
            for row.samples[i] |s|:
                best := ''
                if s.best |b|:
                    best = str(b)
                lines += '%{row.bench.name}\t%{rt.name}\t%{s.first}\t%{best}\t%{s.probe}'
    return lines.join('\n') + '\n'

fn main():
    cfg := parse_args()
    runtimes := find_runtimes(cfg.cyber)

    for cfg.only |name|:
        known := false
        for Benches |b|:
            known = known or b.matches(name)
        if !known:
            fail('There is no bench `%{name}`.')
    rows := []Row{}
    for Benches |b|:
        chosen := cfg.only.len() == 0
        for cfg.only |name|:
            chosen = chosen or b.matches(name)
        if !chosen:
            continue
        if !os.file_exists('src/test/bench/%{b.name}.cy'):
            fail('There is no `src/test/bench/%{b.name}.cy`. Run this from the repository root.')
        samples := [][]Sample{}
        for 0..runtimes.len():
            samples += []Sample{}
        rows += Row{bench: b, samples: samples}

    -- Find a bad path before the measurements, not after them.
    if cfg.tsv != '':
        write_tsv(cfg.tsv, '')

    fastest_probe := probe()
    results := Map[str, str]{}
    -- A slow machine costs extra rounds. Three times the rounds is the end of it.
    for 0..cfg.runs * 3 |round|:
        pending := false
        for rows |&&row|:
            if row.good(0, fastest_probe * MaxProbe).len() >= cfg.runs:
                continue
            pending = true
            before := probe()
            outs := []?Output{}
            for runtimes |rt|:
                path := 'src/test/bench/%{row.bench.name}.%{rt.ext}'
                if !os.file_exists(path):
                    outs += none
                    continue
                cmd := rt.cmd
                cmd += path
                out := run(cmd)
                expected := results.get_or_put(row.bench.name, out.result).*
                if out.result != expected:
                    eprint('%{row.bench.name}: %{rt.name} printed another result than %{runtimes[0].name}.')
                    eprint('  %{expected}\n  %{out.result}')
                    os.exit(1)
                outs += out
            after := probe()
            slowest := max(before, after)
            fastest_probe = min(fastest_probe, min(before, after))
            for outs |i, out|:
                if out |o|:
                    row.samples[i] += Sample{first: o.first, best: o.best, probe: slowest}
        if !pending:
            break
        eprint('round %{round + 1}: probe %{ms(fastest_probe)} ms')

    limit := fastest_probe * MaxProbe
    for rows |&row|:
        n := row.good(0, limit).len()
        if n < cfg.runs:
            eprint('%{row.bench.name}: the machine was slow. %{n} of %{cfg.runs} samples are good.')
    print_table(&rows, &runtimes, limit)
    if cfg.tsv != '':
        write_tsv(cfg.tsv, to_tsv(&rows, &runtimes))
