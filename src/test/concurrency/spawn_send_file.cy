use t 'test'
use os
use time

-- A `File` is sent to another thread as a new handle that the other thread owns (N-126): its panic closes the handle,
-- and a panic of the thread that sent it does not.

fn read_two(f os.File) -> !str:
    buf := [2]byte(0)
    n := f.read(buf[..])!
    return str(buf[..n])

fn open(path str) -> !os.File:
    return os.open_file(path, .read)

fn read_and_return(f os.File) -> !os.File:
    buf := [2]byte(0)
    _ = f.read(buf[..])!
    return move f

fn write_later(f os.File) -> !void:
    time.sleep(time.millis(300))
    f.write_all('from child\n')!

fn send_and_panic(path str) -> !int:
    f := os.create_file(path)!
    _ = spawn write_later(move f)
    panic('the sender stops')
    return 0

-- A type of the user sends a file that it opens in `@send` with the `@send` of the file.
type Out:
    with NoCopy
    path str
    f    os.File

fn (&Out) @send(dst Thread) -> Out:
    f := os.create_file(self.path, false) !else panic('open failed')
    return Out{path=self.path.@send(dst), f=f.@send(dst)}

fn write_out(o Out) -> !void:
    time.sleep(time.millis(300))
    o.f.write_all('from out\n')!

fn send_out_and_panic(path str) -> !int:
    o := Out{path=path, f=os.create_file(path)!}
    _ = spawn write_out(move o)
    panic('the sender stops')
    return 0

fn panic_with(f os.File, done str) -> !int:
    os.write_file(done, 'x')!
    panic('the receiver stops')
    return 0

fn is_closed(f os.File) -> bool:
    return f.is_closed()

fn print_to(f os.File) -> !void:
    f.write_all('')!

fn read_when_written(path str) -> str:
    for 0..500:
        text := os.read_file(path) !else ''
        if text.len() > 0: return text
        time.sleep(time.millis(10))
    return ''

-- The handle number that the second of two new files gets: it grows when an earlier one was left open.
fn next_fd(path str) -> !int:
    a := os.open_file(path)!
    b := os.open_file(path)!
    return int(b.fd)

dir := os.make_temp_dir('cy-send')!
os.write_file(dir + '/in', 'abcdef')!
before := next_fd(dir + '/in')!

-- An argument, and the position that both handles share.
f := os.open_file(dir + '/in')!
t.eq((spawn read_two(move f)).await()!, 'ab')

-- A result, and there and back.
r := (spawn open(dir + '/in')).await()!
t.eq(r.read_line()!.?, 'abcdef')
g := (spawn read_and_return(os.open_file(dir + '/in')!)).await()!
t.eq(g.read_line()!.?, 'cdef')

-- The sender panics while the receiver waits.
_ = spawn send_and_panic(dir + '/a')
t.eq(read_when_written(dir + '/a'), 'from child\n')
_ = spawn send_out_and_panic(dir + '/b')
t.eq(read_when_written(dir + '/b'), 'from out\n')

-- A closed file stays closed, and a standard stream needs no new handle.
c := os.open_file(dir + '/in')!
c.close()
t.eq((spawn is_closed(move c)).await(), true)
(spawn print_to(os.stdout())).await()!

-- The receiver panics: its handle is closed. All the threads are done when a new file gets its first number again.
r.close()
g.close()
for 0..3 |i|:
    _ = spawn panic_with(os.open_file(dir + '/in')!, '%{dir}/done%{i}')
    t.eq(read_when_written('%{dir}/done%{i}'), 'x')
for 0..500:
    if next_fd(dir + '/in')! == before: break
    time.sleep(time.millis(10))
t.eq(next_fd(dir + '/in')!, before)
os.remove_dir_all(dir)!

--cytest: pass
