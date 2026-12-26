-- Copies a directory tree to another place and keeps it in step, like `rsync -rt`. The domain version of
-- `examples/copy_tree.cy`: `decide` compares an entry with its copy and names the `Step` to take, `Report.count` adds
-- it up, and `carry_out` takes it, which `-dry` leaves out.
-- A file counts as unchanged when its copy has the same size and the same modification time, in whole seconds. Only the
-- contents and the times are copied: not the permissions, and not links. `-delete` removes what the source does not
-- have any more, and `-dry` only tells what a run would do:
--   cyber examples/files/copy_tree.cy photos backup/photos
--   cyber examples/files/copy_tree.cy -delete -dry photos backup/photos
--   cyber examples/files/copy_tree.cy
-- Without arguments it copies a small tree in a temporary directory, changes it and copies it again.
use os
use path

-- Domain

type Entry enum:
    case directory
    case file Version
    -- A link or a device: a copy of what it points to would not be a copy of it.
    case other

-- What tells one version of a file from another.
type Version:
    size int
    mtime int

-- What brings a copy in step with its original.
type Step enum:
    case keep_directory
    case make_directory
    -- A file that became a directory.
    case replace_by_directory
    case keep_file
    -- The number is the bytes to copy.
    case add_file int
    case update_file int
    -- A directory or a link that became a file.
    case replace_by_file int
    case skip
    -- The source does not have it any more.
    case remove

fn decide(original Entry, copy ?Entry) -> Step:
    switch original:
        case .other:
            return .skip
        case .directory:
            there := copy ?else return .make_directory
            switch there:
                case .directory: return .keep_directory
                else: return .replace_by_directory
        case .file |now|:
            there := copy ?else return Step.add_file(now.size)
            switch there:
                case .file |old|: return if (old == now) .keep_file else Step.update_file(now.size)
                else: return Step.replace_by_file(now.size)

type Report:
    copied int = 0
    updated int = 0
    same int = 0
    removed int = 0
    failed int = 0
    bytes int = 0

fn (&Report) count(step Step):
    switch step:
        case .keep_directory, .make_directory, .skip:
            pass
        case .keep_file:
            self.same += 1
        case .replace_by_directory:
            self.updated += 1
        case .add_file |bytes|:
            self.copied += 1
            self.bytes += bytes
        case .update_file, .replace_by_file |bytes|:
            self.updated += 1
            self.bytes += bytes
        case .remove:
            self.removed += 1

-- Whether `p` is `dir` or below it. `WalkEntry.path` joins with `\` on Windows.
fn under(p str, dir str) -> bool:
    if !p.starts_with(dir):
        return false
    return p.len() == dir.len() or p[dir.len()] == '/' or p[dir.len()] == '\\'

-- Words

-- The line for a step on the entry `p`, or none for a step that changes nothing worth telling.
fn (Step) text(p str) -> ?str:
    return switch self:
        case .add_file => '+ %{p}'
        case .update_file, .replace_by_file => '~ %{p}'
        case .replace_by_directory => '~ %{p}/'
        case .remove => '- %{p}'
        else => none

-- A size in bytes for people: `512 B`, `1.5 KiB`.
fn size(n int) -> str:
    units := [_]str{'B', 'KiB', 'MiB', 'GiB'}
    v, i := float(n), 0
    while v >= 1024 and i < units.len() - 1:
        v /= 1024
        i += 1
    return if (i == 0) '%{n} B' else '%{v.fmt({places: 1})} %{units[i]}'

fn (&Report) summary() -> str:
    res := '%{self.copied} copied, %{self.updated} updated, %{self.same} unchanged, %{self.removed} removed (%{size(self.bytes)})'
    return if (self.failed > 0) res + ', %{self.failed} failed' else res

-- Disk

type Options:
    delete bool = false
    dry bool = false

fn entry_of(info os.FileInfo) -> Entry:
    return switch info.kind:
        case .directory => .directory
        case .file => Entry.file({size: info.size, mtime: info.mtime_sec})
        else => .other

-- The original at `p`. The kind of a walk entry is asked of the file when the directory does not tell (some Linux file
-- systems).
fn original_at(e &os.WalkEntry, p str) -> !Entry:
    switch e.kind:
        case .directory: return .directory
        case .file: return entry_of(os.file_info(p)!)
        case .unknown: return entry_of(os.file_info(p) !else return .other)
        else: return .other

fn copy_at(p str) -> ?Entry:
    return entry_of(os.file_info(p) !else return none)

fn carry_out(step Step, from str, to str) -> !void:
    switch step:
        case .keep_directory, .keep_file, .skip:
            return
        case .make_directory:
            os.create_dir_all(to)!
            return
        case .replace_by_directory:
            remove(to)!
            os.create_dir_all(to)!
            return
        case .remove:
            remove(to)!
            return
        case .replace_by_file:
            remove(to)!
        case .add_file, .update_file:
            pass
    info := os.file_info(from)!
    os.copy_file(from, to)!
    os.set_file_mtime(to, info.mtime_sec, info.mtime_nsec)!

fn remove(p str) -> !void:
    if os.file_info(p)!.kind == .directory:
        os.remove_dir_all(p)!
    else:
        os.remove_file(p)!

-- The paths of the entries under `dst` that are not in `seen`. For a directory, the entries inside it are left out,
-- since they are removed with it. All are found before anything is removed, so that the walk does not read a directory
-- that is going away.
fn extras(dst str, seen &Set[str]) -> ![]str:
    paths := []str{}
    walker := os.open_dir(dst)!.walk()
    while walker.next()! |e|:
        if seen.contains(e.path):
            continue
        paths += e.path
        if e.kind == .directory:
            walker.skip()
    return paths

-- The absolute path of `p`. When `p` is not there yet, it is the absolute path of its parent followed by its name.
fn absolute(p str) -> !str:
    if os.file_exists(p):
        return os.resolve_path(p)
    return absolute(path.dir(p))! + '/' + path.base(p)

-- Program

-- Counts and tells the step for the entry `p`, and then carries it out.
fn take(step Step, p str, r &&Report, src str, dst str, dry bool) -> !void:
    r.count(step)
    if step.text(p) |line|:
        print(line)
    if step == .skip:
        eprint('Skipped `%{p}`: not a file or a directory.')
    if !dry:
        carry_out(step, src + '/' + p, dst + '/' + p)!

fn sync_entry(e &os.WalkEntry, r &&Report, src str, dst str, dry bool) -> !void:
    step := decide(original_at(e, src + '/' + e.path)!, copy_at(dst + '/' + e.path))
    take(step, e.path, r, src, dst, dry)!

fn sync(src str, dst str, opts Options) -> !Report:
    r := Report{}
    if !opts.dry:
        os.create_dir_all(dst)!
    -- The paths under `src`, for `-delete`.
    seen := Set[str]{}
    walker := os.open_dir(src)!.walk()
    -- A directory of the source that could not be read is not in `seen`, so `-delete` would remove its copy.
    complete := true
    while:
        next := walker.next() !else |err|:
            r.failed += 1
            complete = false
            eprint('Could not read a directory under `%{src}`: %{err}')
            continue
        e := next ?else break
        seen.add(e.path)
        sync_entry(&e, &&r, src, dst, opts.dry) !else |err|:
            r.failed += 1
            eprint('Could not copy `%{e.path}`: %{err}')
    -- Without `-dry` the destination is there by now. With it, a destination that is not there has nothing to remove.
    if opts.delete and !complete:
        eprint('Nothing removed, since the source was not read whole.')
    else opts.delete and os.file_exists(dst):
        for extras(dst, &seen)! |p|:
            take(.remove, p, &&r, src, dst, opts.dry)!
    return r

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
