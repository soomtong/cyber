use t 'test'
use os
use time

-- The changes of a batch as `kind name` lines, sorted, with the names relative to `root`.
fn lines(changes []os.Change, root str) -> str:
    var out []str = {}
    for changes |c|:
        name := if (c.path == root) '.' else c.path[root.len() + 1..].replace('\\', '/')
        out += '%{c.kind}'['ChangeKind.'.len()..] + ' ' + name
    out.sort()
    return out.join(', ')

-- The next batch of `w`: a failure rather than a wait without end when none comes.
fn next(w &os.Watcher) -> ![]os.Change:
    return w.wait(time.seconds(5))!.?

-- In a fiber: writes a file after a while.
fn write_later(path str) -> !void:
    time.sleep(time.millis(100))
    os.write_file(path, 'later')!

-- In a fiber: waits for the changes of `w`.
fn wait_changes(w &os.Watcher, out ^ArrayStore[str], root str) -> !void:
    out << lines(w.wait(time.seconds(5))!.?, root)

root := os.make_temp_dir('cyber-watch')!
os.create_dir(root + '/sub')!
os.write_file(root + '/old.txt', 'old')!

-- A batch spans 300 ms of quiet, so that two writes of one step are one batch also on a slow machine.
w := os.watch(root, {debounce: time.millis(300)})!
t.eq(true, w.try_wait()! == none)
t.eq(true, w.wait(time.millis(100))! == none)

-- A new file is `created`, also when it is written right after: one batch.
os.write_file(root + '/a.txt', 'a')!
t.eq('created a.txt', lines(next(&w)!, root))

-- Writing a file that was there before the watch.
os.write_file(root + '/old.txt', 'new')!
t.eq('modified old.txt', lines(next(&w)!, root))

-- Under a directory, and a new directory with a file in it.
os.write_file(root + '/sub/b.txt', 'b')!
t.eq('created sub/b.txt', lines(next(&w)!, root))
os.create_dir(root + '/new')!
os.write_file(root + '/new/c.txt', 'c')!
t.eq('created new, created new/c.txt', lines(next(&w)!, root))

-- Removing and renaming.
os.remove_file(root + '/a.txt')!
t.eq('removed a.txt', lines(next(&w)!, root))
os.rename(root + '/sub/b.txt', root + '/b2.txt')!
t.eq('created b2.txt, removed sub/b.txt', lines(next(&w)!, root))

-- A fiber that waits lets the others run: only it waits.
got := ^ArrayStore[str]{}
scope |s|:
    s.start(wait_changes, {&w, got, root})
    s.start(write_later, {root + '/fiber.txt'})
t.eq(1, got.len())
t.eq('created fiber.txt', got[0])

-- Without `recursive` the directories under it are not watched.
flat := os.watch(root, {recursive: false, debounce: time.millis(300)})!
os.write_file(root + '/sub/deep.txt', 'x')!
os.write_file(root + '/top.txt', 'x')!
t.eq('created top.txt', lines(next(&flat)!, root))
_ = next(&w)!

-- A watch of a file sees that file only, and gives its path as it was given.
one := os.watch(root + '/top.txt')!
os.write_file(root + '/other.txt', 'x')!
os.write_file(root + '/top.txt', 'y')!
changes := next(&one)!
t.eq(1, changes.len())
t.eq(os.ChangeKind.modified, changes[0].kind)
t.eq(root + '/top.txt', changes[0].path)
os.remove_file(root + '/top.txt')!
changes2 := next(&one)!
t.eq(os.ChangeKind.removed, changes2[changes2.len() - 1].kind)

-- A watch of a file whose directory is removed sees it go too.
os.create_dir(root + '/gone')!
os.write_file(root + '/gone/f.txt', 'x')!
inner := os.watch(root + '/gone/f.txt')!
os.remove_dir_all(root + '/gone')!
changes3 := next(&inner)!
t.eq(os.ChangeKind.removed, changes3[changes3.len() - 1].kind)
t.eq(root + '/gone/f.txt', changes3[changes3.len() - 1].path)

t.eq(error.NotFound, os.watch(root + '/nope').unwrap_error())
os.remove_dir_all(root)!

--cytest: pass
