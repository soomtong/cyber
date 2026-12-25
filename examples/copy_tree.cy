-- Copies a directory tree to another place and keeps it in step, like `rsync -rt`: it makes the directories, copies
-- the files that are new or changed, and gives each copy the modification time of its original, so that the next run
-- can tell what changed. A file counts as unchanged when its copy has the same size and the same modification time, in
-- whole seconds. Only the contents and the times are copied: not the permissions, and not links. `-delete` removes what
-- the source does not have any more, and `-dry` only tells what a run would do:
--   cyber examples/copy_tree.cy photos backup/photos
--   cyber examples/copy_tree.cy -delete -dry photos backup/photos
--   cyber examples/copy_tree.cy
-- Without arguments it copies a small tree in a temporary directory, changes it and copies it again.
use os
use path

type Options:
    delete bool = false
    dry    bool = false

type Report:
    copied  int = 0
    updated int = 0
    same    int = 0
    removed int = 0
    failed  int = 0
    bytes   int = 0

fn (&Report) summary() -> str:
    res := '%{self.copied} copied, %{self.updated} updated, %{self.same} unchanged, %{self.removed} removed (%{size(self.bytes)})'
    return if (self.failed > 0) res + ', %{self.failed} failed' else res

-- A size in bytes for people: `512 B`, `1.5 KiB`.
fn size(n int) -> str:
    units := [_]str{'B', 'KiB', 'MiB', 'GiB'}
    v, i := float(n), 0
    while v >= 1024 and i < units.len() - 1:
        v /= 1024
        i += 1
    return if (i == 0) '%{n} B' else '%{v.fmt({places: 1})} %{units[i]}'

-- Whether `p` is `dir` or below it. `WalkEntry.path` joins with `\` on Windows.
fn under(p str, dir str) -> bool:
    if !p.starts_with(dir):
        return false
    return p.len() == dir.len() or p[dir.len()] == '/' or p[dir.len()] == '\\'

-- The absolute path of `p`. When `p` is not there yet, it is the absolute path of its parent followed by its name.
fn absolute(p str) -> !str:
    if os.file_exists(p):
        return os.resolve_path(p)
    return absolute(path.dir(p))! + '/' + path.base(p)

-- The kind of a walk entry, asked of the file when the directory does not tell (some Linux file systems).
fn kind_of(e &os.WalkEntry, full str) -> os.FileKind:
    if e.kind != .unknown:
        return e.kind
    return (os.file_info(full) !else return .unknown).kind

fn sync(src str, dst str, opts Options) -> !Report:
    r := Report{}
    if !opts.dry:
        os.create_dir_all(dst)!
    -- The paths under `src`, for `-delete`.
    seen := Set[str]{}
    walker := os.open_dir(src)!.walk()
    -- A directory of the source that could not be read is not in `seen`, so `-delete` would remove its copy.
    complete := true
    while true:
        next := walker.next() !else |err|:
            r.failed += 1
            complete = false
            eprint('Could not read a directory under `%{src}`: %{err}')
            continue
        e := next ?else break
        seen.add(e.path)
        step(&&r, &e, src, dst, opts) !else |err|:
            r.failed += 1
            eprint('Could not copy `%{e.path}`: %{err}')
    -- Without `-dry` the destination is there by now. With it, a destination that is not there has nothing to remove.
    if opts.delete and !complete:
        eprint('Nothing removed, since the source was not read whole.')
    else opts.delete and os.file_exists(dst):
        for extras(dst, &seen)! |e|:
            r.removed += 1
            print('- %{e.path}')
            if !opts.dry:
                remove(dst + '/' + e.path)!
    return r

-- Copies one entry of the walk.
fn step(r &&Report, e &os.WalkEntry, src str, dst str, opts Options) -> !void:
    from, to := src + '/' + e.path, dst + '/' + e.path
    old := os.file_info(to) !else none
    switch kind_of(e, from):
        case .directory:
            if old |o|:
                if o.kind == .directory:
                    return
                -- A file that became a directory.
                print('~ %{e.path}/')
                r.updated += 1
                if !opts.dry:
                    remove(to)!
            if !opts.dry:
                os.create_dir_all(to)!
        case .file:
            info := os.file_info(from)!
            if old |o|:
                if o.kind == .file and o.size == info.size and o.mtime_sec == info.mtime_sec:
                    r.same += 1
                    return
                r.updated += 1
                print('~ %{e.path}')
                if !opts.dry and o.kind != .file:
                    remove(to)!
            else:
                r.copied += 1
                print('+ %{e.path}')
            r.bytes += info.size
            if !opts.dry:
                os.copy_file(from, to)!
                os.set_file_mtime(to, info.mtime_sec, info.mtime_nsec)!
        else:
            -- A link or a device: a copy of what it points to would not be a copy of it.
            eprint('Skipped `%{e.path}`: not a file or a directory.')

fn remove(p str) -> !void:
    if os.file_info(p)!.kind == .directory:
        os.remove_dir_all(p)!
    else:
        os.remove_file(p)!

-- The entries under `dst` whose paths are not in `seen`. For a directory, the entries inside it are left out, since
-- they are removed with it. All are found before anything is removed, so that the walk does not read a directory that
-- is going away.
fn extras(dst str, seen &Set[str]) -> ![]os.WalkEntry:
    var res []os.WalkEntry = {}
    walker := os.open_dir(dst)!.walk()
    while walker.next()! |e|:
        if seen.contains(e.path):
            continue
        res += e
        if e.kind == .directory:
            walker.skip()
    return res

fn demo() -> !void:
    root := os.make_temp_dir('copy-tree-')!
    src, dst := root + '/photos', root + '/backup'
    os.create_dir_all(src + '/2026/12')!
    os.write_file(src + '/index.txt', 'photos by month\n')!
    os.write_file(src + '/2026/12/snow.jpg', 'pretend this is a photo of snow')!
    os.write_file(src + '/2026/12/tree.jpg', 'and this one a tree')!

    print('First run, everything is new:')
    print(sync(src, dst, {delete: true})!.summary())

    os.write_file(src + '/index.txt', 'photos by month, newest first\n')!
    os.remove_file(src + '/2026/12/tree.jpg')!
    os.create_dir_all(src + '/2027/01')!
    os.write_file(src + '/2027/01/fireworks.jpg', 'bang')!
    print('\nSecond run, after a change, a new month and a removal:')
    print(sync(src, dst, {delete: true})!.summary())

    print('\nThird run, nothing to do:')
    print(sync(src, dst, {delete: true})!.summary())
    os.remove_dir_all(root)!

fn main() -> !void:
    args := os.parse_args({'delete', 'dry'})
    paths := args.rest[1..]
    if paths.len() == 0:
        demo()!
        return
    if paths.len() != 2:
        eprint('Usage: cyber copy_tree.cy [-delete] [-dry] <source> <destination>')
        os.exit(2)
    src, dst := paths[0], paths[1]
    if (os.file_info(src) !else none)?.kind != .directory:
        eprint('`%{src}` is not a directory.')
        os.exit(1)
    if (os.file_info(dst) !else none)?.kind |kind|:
        if kind != .directory:
            eprint('`%{dst}` is there and is not a directory.')
            os.exit(1)
    -- A copy into itself would never end, and `-delete` would remove the source from the destination around it.
    abs_src, abs_dst := absolute(src)!, absolute(dst)!
    if under(abs_dst, abs_src) or under(abs_src, abs_dst):
        eprint('`%{src}` and `%{dst}` must not be inside each other.')
        os.exit(1)
    opts := Options{delete: args.contains('delete'), dry: args.contains('dry')}
    report := sync(src, dst, opts)!
    print(if (opts.dry) 'Would do: ' + report.summary() else report.summary())
    if report.failed > 0:
        os.exit(1)
