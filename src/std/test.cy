use diff
use meta

--| Assertions, and a runner of named cases. An assertion panics when it fails:
--| ```cy
--| use test
--|
--| a := 123 + 321
--| test.eq(444, a)
--| ```
--| A test file gives its cases to `run`, which runs each on a thread of its own, reports the ones that failed with
--| where, and panics at the end when any did. `cyber test` runs every file named `*_test.cy`:
--| ```cy
--| use test
--|
--| fn adds() -> !void:
--|     test.eq(4, 2 + 2)
--|
--| fn parses() -> !void:
--|     test.eq(42, int.parse('42')!)
--|
--| test.run({
--|     test.it('adds', adds),
--|     test.it('parses', parses),
--| })
--| ```

--| Panics if `pred` is `false`.
fn assert(pred bool):
    if !pred:
        panic('Expected `true`, found `false`.')

--| Panics if the two values are not equal. When they take more than one line, as texts with line breaks and values
--| of structs and lists do, the message shows the lines that differ: those of `exp` with `-` and those of `act` with
--| `+`.
fn eq(exp %T, act T):
    if exp != act:
        #if T == str:
            if exp.contains('\n') or act.contains('\n'):
                panic('Expected and found texts differ:\n%{lines_differ(exp, act)}')
            panic('Expected `%{exp}`, found `%{act}`.')
        #else:
            a := dump_str(&exp, 0)
            b := dump_str(&act, 0)
            if a.contains('\n') or b.contains('\n'):
                if a == b:
                    -- A NaN field, or a reference whose target `dump_str` does not show.
                    panic('Expected and found values are not equal, but print the same:\n%{a}')
                panic('Expected and found values differ:\n%{lines_differ(a + '\n', b + '\n')}')
            panic('Expected `%{exp}`, found `%{act}`.')

-fn lines_differ(a str, b str) -> str:
    patch := diff.unified(a, b, {from: 'expected', to: 'found'})
    -- The two header lines say nothing here.
    second := patch.index('\n+++ ') ?else return patch
    rest := patch[second + 1..]
    body := rest[(rest.index('\n') ?else 0) + 1..]
    return if (body.ends_with('\n')) body[0..body.len() - 1] else body

fn eq_type(exp type, act type):
    if exp != act:
        meta.error('Expected `' + type.name(exp) + '`, found `' + type.name(act) + '`.')

--| This will be deprecated once `eq_span` can accept `AsSpan[%T]`.
fn eq_slice(exp []%T, act []T):
    eq_span(exp.span(), act.span())

--| Panics unless the two spans have the same length and equal elements.
fn eq_span(exp [&const]%T, act [&const]T):
    if exp.len() != act.len():
        fail('The lengths differ: expected %{exp.len()}, found %{act.len()}.')
    for exp |i, elem|:
        if elem != act[i]:
            fail('Expected %{elem}, found %{act[i]}.\nAt element %{i}.')

--| Panics if the two numbers differ by 1e-5 or more. A NaN is near no number, not even a NaN, as in Python's
--| `math.isclose`. An infinity is near the same infinity only. Two equal numbers pass whatever the `epsilon`.
fn eq_near(exp float, act float):
    eq_near(exp, act, 1e-5)

--| `eq_near` with the difference `epsilon`.
fn eq_near(exp float, act float, epsilon float):
    if exp == act:
        return
    -- A NaN difference is not less than `epsilon` (N-270).
    if !((exp - act).abs() < epsilon):
        fail('Expected `%{exp}` within `%{epsilon}`, found `%{act}`.')

fn fail():
    panic('AssertError')

fn fail(msg str):
    panic('AssertError: ' + msg)
    

--| What a case of `run` is: a test, a test left out, the tests that run alone, or a benchmark.
type CaseKind enum:
    case test
    case skip
    case only
    case bench

--| A named case of `run`. `it`, `skip`, `only` and `bench` make one.
type Case:
    name str
    func Func[fn() -> !void]
    kind CaseKind = .test
    --| Whether the case runs on a thread of its own. `on_main` makes a case that does not.
    isolated bool = true

--| A test: it fails when it panics, as a failed assertion does, or returns an error.
fn it(name str, func Func[fn() -> !void]) -> Case:
    return {name: name, func: func}

--| A test that runs on the main thread, for code that uses a `global` holding heap values, which a spawned thread
--| cannot read. A panic there ends the run, so the cases after it do not run.
fn on_main(name str, func Func[fn() -> !void]) -> Case:
    return {name: name, func: func, isolated: false}

--| A test that `run` leaves out and counts as skipped.
fn skip(name str, func Func[fn() -> !void]) -> Case:
    return {name: name, func: func, kind: .skip}

--| A test that runs with the other `only` cases, while the rest are left out: to work on a few cases. A run with an
--| `only` case fails at the end, even when its cases pass, so that it does not pass in CI by accident. Make them `it` again before you commit.
fn only(name str, func Func[fn() -> !void]) -> Case:
    return {name: name, func: func, kind: .only}

--| A benchmark: `run` calls `func` many times and reports the time of one call. Benchmarks run only with
--| `cyber test -bench` (the variable `CYTEST_BENCH=1`), alone, one after another.
fn bench(name str, func Func[fn() -> !void]) -> Case:
    return {name: name, func: func, kind: .bench}

--| Runs the cases in order and prints a line for each: `ok`, `FAIL` with the message and the line where it failed,
--| `skip`, or the times of a benchmark. Each test runs on a thread of its own, so a panic ends only its case, and a
--| case cannot read a managed `global` (a closure gets a copy of what it captured). On WASI, which has no threads, a
--| panic ends the run.
--|
--| After the cases it prints the counts, and panics when a case failed or `only` was used, so the exit status of the
--| script is 1. `cyber test -filter=text` runs the cases whose name contains `text` (the variable `CYTEST_FILTER`).
#[runs_script]
fn run(cases [&const]Case):
    filter := env_('CYTEST_FILTER')
    benches := env_('CYTEST_BENCH') == '1'
    -- `cyber test` reads the counts from a line of its own and prints the summary itself.
    -- A `run` inside a case, on a thread of the outer `run`, reports like a file run on its own: its panic fails the
    -- outer case, where an exit would end the whole file.
    token := if (is_main_thread_()) env_('CYTEST_CLI') else ''
    from_cli := token.len() > 0
    has_only := false
    for cases |c|:
        if c.kind == .only and (filter.len() == 0 or c.name.contains(filter)):
            has_only = true
    var counts Counts = {}
    start := mono_ns_()
    for cases |c|:
        if filter.len() > 0 and !c.name.contains(filter):
            continue
        switch c.kind:
            case .skip:
                print('skip  %{c.name}')
                counts.skipped += 1
            case .bench:
                if benches:
                    run_bench(&c, &&counts)
            else:
                if has_only and c.kind != .only:
                    counts.left_out += 1
                    continue
                run_case(&c, &&counts)
    ran := counts.passed + counts.failed
    if from_cli:
        print('@@cyber-test %{token} %{counts.passed} %{counts.failed} %{counts.skipped} %{counts.left_out} %{counts.benches} %{if (has_only) 1 else 0}')
        if counts.failed > 0 or has_only:
            exit_(1)
        return
    var parts []str = {'%{counts.passed} passed', '%{counts.failed} failed'}
    if counts.skipped > 0:
        parts << '%{counts.skipped} skipped'
    if counts.left_out > 0:
        parts << '%{counts.left_out} left out by `only`'
    if counts.benches > 0:
        parts << if (counts.benches == 1) '1 benchmark' else '%{counts.benches} benchmarks'
    print('\n%{parts.join(', ')} (%{duration_text(mono_ns_() - start)})')
    if ran + counts.skipped + counts.benches == 0 and filter.len() > 0:
        print('No case has `%{filter}` in its name.')
    if counts.failed > 0:
        panic('%{counts.failed} of %{ran} cases failed.')
    if has_only:
        panic('The run had `only` cases, so it fails. Make them `it` again.')

-type Counts:
    passed   int = 0
    failed   int = 0
    skipped  int = 0
    left_out int = 0
    benches  int = 0

#[runs_script]
-fn run_case(c &Case, counts &&Counts):
    t0 := mono_ns_()
    #if meta.system() == .wasi:
        run_here(c, counts, t0)
    #else:
        if !c.isolated:
            run_here(c, counts, t0)
            return
        f := spawn call(c.func)
        how := f.outcome()
        took := duration_text(mono_ns_() - t0)
        switch how:
            case .done:
                (move how.!done) !else |err|:
                    report_failure(c.name, took, 'It returned `%{err}`.', '')
                    counts.failed += 1
                    return
                print('ok    %{c.name} (%{took})')
                counts.passed += 1
            case .panicked |msg|:
                hint := if (msg.contains('A spawned thread cannot use the global')) '\nMake it `test.on_main` to run it on the main thread.' else ''
                report_failure(c.name, took, msg + hint, f.panic_trace())
                counts.failed += 1
            case .cancelled:
                report_failure(c.name, took, 'It was cancelled.', '')
                counts.failed += 1

-- Runs a case on this thread: a panic ends the run.
#[runs_script]
-fn run_here(c &Case, counts &&Counts, t0 int):
    res := call(c.func)
    took := duration_text(mono_ns_() - t0)
    res !else |err|:
        report_failure(c.name, took, 'It returned `%{err}`.', '')
        counts.failed += 1
        return
    print('ok    %{c.name} (%{took})')
    counts.passed += 1

#[runs_script]
-fn call(func Func[fn() -> !void]) -> !void:
    return func()

-fn report_failure(name str, took str, msg str, trace str):
    var out []str = {'FAIL  %{name} (%{took})'}
    text := if (msg.ends_with('\n')) msg[0..msg.len() - 1] else msg
    for text.split('\n') |line|:
        out << '      %{line}'
    where := user_frame(trace)
    if where.len() > 0:
        out << '      at %{where}'
    print(out.join('\n'))

-- The first frame of the trace in a file, not in a standard module (a path without a separator, as `test:20:9`), as
-- its header and source line: where the case failed.
-fn user_frame(trace str) -> str:
    lines := trace.split('\n')
    for lines |i, line|:
        path := frame_path(line) ?else continue
        if !path.contains('/') and !path.contains('\\'):
            continue
        head := line[0..line.len() - 1]
        if i + 1 < lines.len() and lines[i + 1].trim().len() > 0 and frame_path(lines[i + 1]) == none:
            return '%{head}\n        %{lines[i + 1].trim()}'
        return head
    return ''

-- The path of a frame header `path:line:col name:`, or none for another line.
-fn frame_path(line str) -> ?str:
    if !line.ends_with(':') or line.starts_with(' '):
        return none
    sp := line.last_index(' ') ?else return none
    at := line[0..sp]
    c2 := at.last_index(':') ?else return none
    c1 := at[0..c2].last_index(':') ?else return none
    if !all_digits(at[c2 + 1..]) or !all_digits(at[c1 + 1..c2]):
        return none
    return at[0..c1]

-fn all_digits(s str) -> bool:
    if s.len() == 0:
        return false
    for s.span() |b|:
        if b < byte('0') or b > byte('9'):
            return false
    return true

-- Calls `c.func` in batches until it has run for about a second, and reports the median time of one call.
#[runs_script]
-fn run_bench(c &Case, counts &&Counts):
    counts.benches += 1
    -- Batches of 1, then larger ones until a batch takes about 10 ms, so that the clock is read seldom. The first calls
    -- warm up, and a first call that is slower than the rest does not decide the size.
    batch := 1
    while true:
        t0 := mono_ns_()
        for 0..batch:
            call(c.func) !else |err|:
                report_failure(c.name, duration_text(mono_ns_() - t0), 'It returned `%{err}`.', '')
                counts.failed += 1
                return
        took := max(mono_ns_() - t0, 1)
        if took >= 10000000 or batch >= 1000000000:
            break
        -- Aim at 12 ms from the time of this batch, growing by 100 times at most.
        batch = max(batch + 1, min(batch * 100, batch * 12000000 / took))
    var samples []float = {}
    total := 0
    iterations := 0
    while total < 1000000000 and samples.len() < 100:
        s0 := mono_ns_()
        for 0..batch:
            call(c.func) !else |err|:
                report_failure(c.name, duration_text(mono_ns_() - s0), 'It returned `%{err}`.', '')
                counts.failed += 1
                return
        took := mono_ns_() - s0
        total += took
        iterations += batch
        samples << float(took) / float(batch)
    samples.sort()
    median := samples[samples.len() / 2]
    mean := 0.0
    for samples |x|:
        mean += x
    mean = mean / float(samples.len())
    var_sum := 0.0
    for samples |x|:
        var_sum += (x - mean) * (x - mean)
    dev := if (samples.len() > 1) (var_sum / float(samples.len() - 1)) ** 0.5 else 0.0
    spread := if (mean > 0.0) dev / mean * 100.0 else 0.0
    print('bench %{c.name}: %{ns_text(median)}/op (median of %{samples.len()}, ±%{spread.fmt({places: 1})}%, %{iterations} calls)')

-fn duration_text(ns int) -> str:
    return ns_text(float(ns))

-fn ns_text(ns float) -> str:
    if ns < 1000.0:
        return '%{ns.fmt({places: 0})} ns'
    if ns < 1000000.0:
        return '%{(ns / 1000.0).fmt({places: 2})} µs'
    if ns < 1000000000.0:
        return '%{(ns / 1000000.0).fmt({places: 2})} ms'
    return '%{(ns / 1000000000.0).fmt({places: 2})} s'

#[bind] -fn env_(name str) -> str
#[bind] -fn mono_ns_() -> int
#[bind] -fn exit_(status int) -> never
#[bind] -fn is_main_thread_() -> bool
