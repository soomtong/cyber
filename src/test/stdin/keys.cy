-- Reads keys in a terminal: `src/tools/verify.sh` (step 16) runs `cyber keys.cy <cyber>`, and this script runs
-- `keys_child.cy` with that cyber in an `os.Pty` and types at it. After each way of ending (the end of the script,
-- `os.exit`, a panic, Ctrl-C), `stty` shows the terminal as it was: raw mode went away. On Windows the terminal is a
-- pseudo console, whose console host turns the bytes that are typed into key events and back.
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

-- Whether `parts` come in `text` in this order. A pseudo console moves the cursor between lines of its own.
fn in_order(text str, parts []str) -> bool:
    var rest str = text
    for parts |part|:
        i := rest.index(part) ?else return false
        rest = rest[i + part.len()..]
    return true

-- Runs the child in `mode` in a pseudo console, types `keys` and then `last`, and returns what came and the exit code.
type Ran:
    out str
    code int

fn run_windows(mode str, keys str, last str) -> !Ran:
    p := os.cmd({cyber(), child, mode}).timeout(time.seconds(30)).start_pty()!
    out := until(&p, if (mode == 'input') 'ready' else 'raw')!
    p.write(keys)!
    time.sleep(time.millis(200))
    p.write(last)!
    out += p.read_all()!
    return {out: out, code: p.wait_code()!}

fn main_windows() -> !void:
    got := run_windows('keys', 'a\x1b[A\x1b[1;5D\xed\x95\x9c\t\x7f\x1bOP\x1b[15~\x1bx\x1b', 'q')!
    test.eq(true, in_order(got.out, {'key a', 'key up', 'key ctrl+left', 'key 한', 'key tab', 'key backspace', 'key f1',
        'key f5', 'key alt+x', 'key escape', 'key q'}))
    test.eq(0, got.code)
    -- A console reads in the code page of the console, CP949 on a Korean Windows: `os.input` reads it as UTF-16.
    line := run_windows('input', 'bob한글\r', 'z')!
    test.eq(true, line.out.contains('name bob한글 key z'))
    test.eq(0, line.code)
    -- Ctrl-C at a prompt ends the program, and is not the end of the input.
    prompt := run_windows('input', 'ab', '\x03')!
    test.eq(false, prompt.out.contains('name'))
    test.eq(3221225786, prompt.code)
    -- Ctrl-C ends the program (`STATUS_CONTROL_C_EXIT`), and without signals it is a key.
    stopped := run_windows('keys', '', '\x03')!
    test.eq(3221225786, stopped.code)
    nosig := run_windows('nosig', '\x03', 'q')!
    test.eq(true, in_order(nosig.out, {'key ctrl+c', 'key q'}))
    test.eq(0, nosig.code)

if meta.system() != .windows:
    main_posix()!
else:
    main_windows()!
print('done')
