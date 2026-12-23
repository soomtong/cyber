-- N-126: a `File` that a user `@send` reopened for the child thread is cleaned up with the sending thread.
-- The sending spawn thread panics; the child's later write fails (its fd was closed).
use os
use time
type H:
    with NoCopy
    f os.File
    path str
fn open(path str) -> os.File:
    return os.create_file(path, false) !else panic('open failed')
fn (&H) @send(dst Thread) -> H:
    return H{f = open(self.path), path = self.path.@send(dst)}
fn child(h H) -> int:
    time.sleep(time.millis(300))
    n := h.f.write('from child\n') !else -1
    print('child wrote %{n}')
    return n
fn parent(path str) -> int:
    h := H{f = open(path), path = path}
    _ = spawn child(move h)
    time.sleep(time.millis(50))
    panic('parent stops')
    return 1
dir := os.make_temp_dir('cy-n126')!
_ = spawn parent(dir + '/b4.out')
time.sleep(time.millis(700))
print('file: ' + (os.read_file(dir + '/b4.out') !else 'unreadable'))
os.remove_dir_all(dir)!
print('done')
