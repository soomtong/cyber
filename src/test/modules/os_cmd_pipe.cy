use os
use time
use t 'test'

-- `Cmd.pipe` with the programs that `sh` runs, on Windows too (`os_cmd.cy` skips Windows).

fn sh(script str) -> os.Cmd:
    return os.cmd({'sh', '-c', script})

t.eq('b\n', sh('echo a; echo b').pipe(sh('while read x; do last=$x; done; echo $last')).read()!)

-- Three programs, and the text of `stdin` through all of them.
t.eq('[<hi>]\n', os.cmd({'cat'}).stdin('hi').pipe(sh('echo "<$(cat)>"')).pipe(sh('echo "[$(cat)]"')).read()!)

-- More than a pipe holds.
big := 'x'.repeat(1000000)
t.eq(1000000, os.cmd({'cat'}).stdin(big).pipe(os.cmd({'cat'})).read()!.len())

-- A program that ends without reading its input.
t.eq('done\n', sh('echo a').pipe(sh('echo done')).read()!)

-- A program that writes on after the next one ended is not a failure.
t.eq('y\n', os.cmd({'yes'}).pipe(os.cmd({'head', '-n', '1'})).read()!)

-- The exit code is that of the last program that failed.
t.eq(3, sh('exit 3').pipe(os.cmd({'cat'})).run_status()!.code)
t.eq(4, sh('exit 3').pipe(sh('cat; exit 4')).run_status()!.code)

-- A program that is not there, after one that was started.
t.eq('not found', sh('echo a').pipe(os.cmd({'no-such-program-xyz'})).read() !else 'not found')

-- A time limit stops every program of the pipe.
start := time.now()
try:
    _ = os.cmd({'sleep', '20'}).pipe(os.cmd({'cat'})).timeout(time.millis(300)).read()!
    t.fail()
else |e|:
    t.eq(error.TimedOut, e)
t.assert(time.now() - start < time.seconds(10))

-- Also when a program that `sh` started runs on and holds the pipes.
start = time.now()
for {sh('sleep 8; echo'), sh('sleep 8; echo').pipe(os.cmd({'cat'}))} |c|:
    t.eq('timed out', c.timeout(time.millis(300)).read() !else 'timed out')
t.assert(time.now() - start < time.seconds(6))

-- Read while it runs.
p := sh('echo one; echo two').pipe(os.cmd({'cat'})).start()!
t.eq('one', p.read_line()!.?)
t.eq('two', p.read_line()!.?)
t.eq(0, p.wait_code()!)
-- `p` goes away after its end, while another command runs.
q := sh('echo a; sleep 1; echo b').pipe(os.cmd({'cat'})).start()!
t.eq('a', q.read_line()!.?)
_ = move p
t.eq('b', q.read_line()!.?)

--cytest: pass
