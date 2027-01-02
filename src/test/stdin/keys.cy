-- Reads keys in a terminal: `src/tools/verify.sh` (step 16) runs `cyber keys.cy <cyber>`, and this script runs
-- `keys_child.cy` with that cyber in an `os.Pty` and types at it. After each way of ending (the end of the script,
-- `os.exit`, a panic, Ctrl-C), `stty` shows the terminal as it was: raw mode went away. POSIX only.
use meta
use os
use time
use test

-- The cyber to run, the last argument.
fn cyber() -> str:
    args := os.args()
    return args[args.len() - 1]

-- verify.sh runs from the root of the repository.
const child = 'src/test/stdin/keys_child.cy'

-- Reads until `text` came and returns all that came.
fn until(p &os.Pty, text str) -> !str:
    out := ''
    end := time.monotonic() + time.seconds(20)
    while !out.contains(text):
        if time.monotonic() > end:
            return error.TimedOut
        chunk := p.read(time.millis(100))! ?else return error.Closed
        out += chunk
    return out

-- Runs the child in `mode`, types `keys` after it is in raw mode and then `last`, and returns what came, without `\r`.
fn run(mode str, keys str, last str) -> !str:
    -- The `trap` keeps the shell alive after a Ctrl-C, which ends the child by its default action.
    script := 'trap "echo int" INT; "$0" "$1" "$2"; echo "rc=$?"; stty -a | tr " " "\\n" | ' +
        'grep -E "^-?(icanon|echo|isig)$" | tr "\\n" " "; echo'
    p := os.cmd({'sh', '-c', script, cyber(), child, mode}).start_pty()!
    out := until(&p, if (mode == 'select_int') '> a' else 'raw')!
    p.write(keys)!
    -- A lone Escape is told apart by a pause after it.
    time.sleep(time.millis(200))
    p.write(last)!
    out += p.read_all()!
    _ = p.wait()!
    return out.replace('\r', '')

fn main_posix() -> !void:
    restored := 'icanon isig echo'
    -- Keys by name, not echoed; a pause tells a lone Escape from the start of a sequence.
    got := run('keys', 'a\x1b[A\x1b[1;5D\xed\x95\x9c\t\x7f\x1bOP\x1b[15~\x1bx\x1b', 'q')!
    test.eq(true, got.contains('raw\nkey a\nkey up\nkey ctrl+left\nkey 한\nkey tab\nkey backspace\nkey f1\nkey f5\nkey alt+x\nkey escape\nkey q\nrc=0\n' + restored))
    test.eq(true, run('keys', '', 'x')!.contains('key x\nrc=4\n' + restored))
    test.eq(true, run('keys', '', 'p')!.contains('panic: boom'))
    test.eq(true, run('keys', '', 'p')!.contains('rc=1\n' + restored))
    test.eq(true, run('keys', '', '\x03')!.contains('int\nrc=130\n' + restored))
    -- `os.input` reads `bob` and leaves `z`, which is the next key.
    q := os.cmd({cyber(), child, 'input'}).start_pty()!
    _ = until(&q, 'ready')!
    q.write('bob\nz')!
    test.eq(true, until(&q, 'name bob key z')!.len() > 0)
    _ = q.wait()!
    -- `select` moves with the keys and wraps around; `confirm` takes one key, and Enter its default.
    m := os.cmd({cyber(), child, 'select'}).start_pty()!
    shown := until(&m, '> item 1')!
    m.write('\x1b[B\x1b[Bjk\x1b[A\x1b[A\x1b[A')!
    shown += until(&m, '> item 15')!
    m.write('\r')!
    shown += until(&m, 'Sure? [y/N] ')!
    m.write('y')!
    shown += until(&m, 'Again? [Y/n] ')!
    m.write('\r')!
    shown += until(&m, 'sure true')!
    _ = m.wait()!
    -- The cursor is shown again.
    test.eq(true, shown.contains('\x1b[?25h'))
    -- Ctrl-C with a `Trap` that started and ended in another order than raw mode.
    test.eq(true, run('trap_first', '', '\x03')!.contains('int\nrc=130\n' + restored))
    test.eq(true, run('trap_between', '', '\x03')!.contains('int\nrc=130\n' + restored))
    -- Ctrl-C in `select` shows the cursor again and ends the program by SIGINT, which it sends to itself only.
    sel := run('select_int', '', '\x03')!
    test.eq(true, sel.contains('\x1b[?25h'))
    test.eq(true, sel.contains('rc=130\n' + restored))
    -- Without signals, Ctrl-C is a key.
    test.eq(true, run('nosig', '\x03', 'q')!.contains('key ctrl+c\nkey q\nrc=0\n' + restored))

if meta.system() != .windows:
    main_posix()!
print('done')
