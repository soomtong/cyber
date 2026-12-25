-- Adds up the sizes of the files in a directory tree, like `du -d1 | sort -h`, with the work split over threads. Each
-- directory is a thread of a `scope` down to `-split` levels: `s.spawn` starts one per subdirectory, and the block of
-- the parent joins them, so a parent adds up its children only after all of them ended. Below that a thread walks
-- its part alone. The subdirectories of the root come out with the largest first. The sizes are those of the files'
-- contents, not of the blocks on the disk, and a file with more than one name (a hard link) counts under each.
--
-- The scope owns the threads. When the `-timeout` is due, the scope of `measure` cancels the scan: a thread stops
-- where it waits for its own children (a nested `scope` is such a place), and the scope waits until all of them
-- ended, so no thread is left running. A thread below `-split` does not wait, and walks its part to the end first.
-- An entry that cannot be read is reported and counted, the scan goes on, and the exit code is then 1.
--   cyber examples/tree_size.cy ~/src
--   cyber examples/tree_size.cy -top=5 -split=2 -timeout=3s /usr
--   cyber examples/tree_size.cy
-- Without arguments it looks at a temporary tree with a few files.
use os
use time

type Usage:
    path    str
    bytes   int
    files   int
    -- The directories and files that could not be read.
    errors  int
    -- The subdirectories of the root, each without its own subdirectories. Empty for a directory below the root.
    subdirs []Usage

fn (&&Usage) add(child Usage, keep bool):
    self.bytes += child.bytes
    self.files += child.files
    self.errors += child.errors
    if keep:
        self.subdirs += {path: child.path, bytes: child.bytes, files: child.files, errors: child.errors, subdirs: {}}

-- The space of the tree at `path`. A directory above `split` levels scans its subdirectories on threads of its own
-- scope. Their results are taken inside the block, where the scope cannot have cancelled them. Links are not
-- followed, so the scan of a tree that links to itself ends.
fn scan(path str, depth int, split int) -> !Usage:
    u := Usage{path: path, bytes: 0, files: 0, errors: 0, subdirs: {}}
    entries := os.read_dir(path) !else |err|:
        eprint('Could not read `%{path}`: %{err}')
        u.errors = 1
        return u
    dirs := []str{}
    for entries |e|:
        if e.kind == .sym_link:
            continue
        p := path.trim_right('/') + '/' + e.name
        if e.kind == .directory:
            dirs += p
            continue
        -- `link_info` does not follow a link. An entry can still be a link here, when the file system does not tell the
        -- kind (`.unknown`).
        info := os.link_info(p) !else |err|:
            eprint('Could not read `%{p}`: %{err}')
            u.errors += 1
            continue
        if info.kind == .directory:
            dirs += p
        else info.kind == .file:
            u.files += 1
            u.bytes += info.size
    if depth < split:
        scope |s|:
            parts := []Future[!Usage]{}
            for dirs |p|:
                parts += s.spawn(scan, {p, depth + 1, split})
            for parts |part|:
                u.add(part.await()!, depth == 0)
    else:
        for dirs |p|:
            u.add(scan(p, depth + 1, split)!, depth == 0)
    return u

-- The scan of `root`, owned by a scope. When `timeout` is due before it ends, the scope cancels every thread under
-- it and `join` fails with `error.TimedOut`. The deadline covers the threads and the fibers of the scope, not the code
-- that runs the scope: an `await` there would wait past it, so `join` waits, and the result is taken after it.
fn measure(root str, split int, timeout Duration) -> !Usage:
    s := Scope.new()
    s.timeout(timeout)
    whole := s.spawn(scan, {root, 0, split})
    s.join()!
    return whole.await()!

-- A size in bytes for people: `512 B`, `1.5 KiB`.
fn size(n int) -> str:
    units := [_]str{'B', 'KiB', 'MiB', 'GiB', 'TiB'}
    v, i := float(n), 0
    while v >= 1024 and i < units.len() - 1:
        v /= 1024
        i += 1
    return if (i == 0) '%{n} B' else '%{v.fmt({places: 1})} %{units[i]}'

-- A row of the table: the size, the number of files and the path.
fn row(bytes int, files int, path str) -> str:
    count := '%{files}'
    return '%{size(bytes).pad_left(10)}  %{count.pad_left(7)} files  %{path}'

fn show(u &Usage, top int):
    subdirs := u.subdirs.clone()
    subdirs.sort(|a, b| a.bytes > b.bytes or (a.bytes == b.bytes and a.path < b.path))
    shown := if (top < subdirs.len()) top else subdirs.len()
    for subdirs[0..shown] |d|:
        print(row(d.bytes, d.files, d.path))
    if shown < subdirs.len():
        print('%{''.pad_left(10)}  (%{subdirs.len() - shown} more)')
    print(row(u.bytes, u.files, '%{u.path} in all'))
    if u.errors > 0:
        print(if (u.errors == 1) '1 entry could not be read.' else '%{u.errors} entries could not be read.')

fn demo() -> !void:
    dir := os.make_temp_dir('tree-size-')!
    for {'src/lib', 'src/app/views', 'docs', 'build/cache', 'empty'} |sub|:
        os.create_dir_all(dir + '/' + sub)!
    os.write_file(dir + '/src/lib/parse.cy', 'line\n'.repeat(300))!
    os.write_file(dir + '/src/app/main.cy', 'line\n'.repeat(100))!
    os.write_file(dir + '/src/app/views/list.cy', 'line\n'.repeat(80))!
    os.write_file(dir + '/docs/guide.md', 'text\n'.repeat(500))!
    os.write_file(dir + '/build/cache/a.bin', 'x'.repeat(4096))!
    os.write_file(dir + '/build/cache/b.bin', 'x'.repeat(2048))!
    os.write_file(dir + '/README.md', 'hello\n')!
    u := measure(dir, 3, time.seconds(10))!
    -- The temporary directory differs on every run.
    u.path = '.'
    for u.subdirs |&&d|:
        d.path = d.path[dir.len() + 1..]
    show(&u, 10)
    os.remove_dir_all(dir)!

fn main() -> !void:
    args := os.parse_args({'top', 'split', 'timeout'})
    roots := args.rest[1..]
    if roots.len() == 0:
        demo()!
        return
    top := int.parse(args.get('top') ?else '10') !else -1
    split := int.parse(args.get('split') ?else '3') !else -1
    limit := args.get('timeout') ?else '1m'
    timeout := time.parse_duration(limit) !else time.seconds(0)
    if top < 0 or split < 0 or timeout <= time.seconds(0):
        eprint('Expected `-top=N`, `-split=N` and `-timeout` like `30s`.')
        os.exit(2)
    failed := false
    for roots |i, arg|:
        if i > 0:
            print('')
        -- `/` stays itself, `dir/` is shown as `dir`.
        root := if (arg.len() > 1) arg.trim_right('/') else arg
        u := measure(root, split, timeout) !else |err|:
            if err == error.TimedOut:
                eprint('`%{root}` took longer than %{limit}: stopped.')
            else:
                eprint('Could not measure `%{root}`: %{err}')
            failed = true
            continue
        show(&u, top)
        failed = failed or u.errors > 0
    if failed:
        os.exit(1)
