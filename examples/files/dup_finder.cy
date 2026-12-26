-- Finds files with the same contents under the given directories, like `fdupes`. The domain version of
-- `examples/dup_finder.cy`: which files are worth comparing, how they fall into groups and how much space the copies
-- waste is decided without touching a file. The two questions that need the disk, the hash of a file and whether two
-- files are the same, come in as the functions of `Contents`, so a test can answer them from memory.
--   cyber examples/files/dup_finder.cy ~/Downloads ~/Desktop
--   cyber examples/files/dup_finder.cy -min=1048576 photos
--   cyber examples/files/dup_finder.cy
-- A file that cannot be read is reported and left out, and the exit code is then 1. Without arguments it looks in a
-- temporary directory with a few files.
use os

-- Domain

-- One file, whatever its names: `inode` is unique only on one device.
type FileId(device int, inode int)

type File:
    path str
    size int
    -- None where the system does not tell which file it is (Windows, for one that cannot be opened).
    id ?FileId

-- Files with the same contents.
type Copies:
    size int
    paths []str

-- All but one of the copies are waste.
fn (&Copies) wasted() -> int:
    return self.size * (self.paths.len() - 1)

-- What can be asked about the contents of files.
type Contents:
    hash fn(str) -> !int
    same fn(str, str) -> !bool

-- What could not be read.
type Subject enum:
    case path str
    -- A directory somewhere under a root.
    case below str
    -- One of two files that were compared.
    case pair Pair

type Pair(a str, b str)

type Unread:
    what Subject
    err error

type Findings:
    copies []Copies
    unread []Unread

-- Files of one size, the only ones that can be the same. Leaves out the empty ones, the ones below `min` and every
-- other name of a file (a hard link), which takes no space.
fn by_size(files &[]File, min int) -> Map[int, []str]:
    sizes := Map[int, []str]{}
    seen := Set[FileId]{}
    for files |f|:
        if f.size == 0 or f.size < min:
            continue
        if f.id |id|:
            if seen.contains(id):
                continue
            seen.add(id)
        sizes.get_or_put(f.size, {}).append(f.path)
    return sizes

-- The groups of the same contents among `paths`, which are files of one size. The hash is only a hint: files whose
-- hashes agree are compared, so that a collision cannot join two different files.
fn same_contents(paths &[]str, contents Contents, unread &&[]Unread) -> [][]str:
    by_hash := Map[int, []str]{}
    for paths |p|:
        h := contents.hash(p) !else |err|:
            unread.append({what: Subject.path(p), err: err})
            continue
        by_hash.get_or_put(h, {}).append(p)
    groups := [][]str{}
    for by_hash |entry|:
        -- Files of one hash that are not the same go on to groups of their own.
        rest := entry.value
        while rest.len() > 1:
            first := rest[0]
            group, others := []str{first}, []str{}
            for rest[1..] |p|:
                same := contents.same(first, p) !else |err|:
                    unread.append({what: Subject.pair({first, p}), err: err})
                    others += p
                    continue
                if same:
                    group += p
                else:
                    others += p
            if group.len() > 1:
                group.sort()
                groups += group
            rest = others
    return groups

-- The copies among `files`, the most wasted space first and then by the first path.
fn find_copies(files &[]File, min int, contents Contents) -> Findings:
    copies, unread := []Copies{}, []Unread{}
    for by_size(files, min) |entry|:
        if entry.value.len() < 2:
            continue
        for same_contents(&entry.value, contents, &&unread) |paths|:
            copies += Copies{size: entry.key, paths: paths}
    copies.sort(|a, b| a.wasted() > b.wasted() or (a.wasted() == b.wasted() and a.paths[0] < b.paths[0]))
    return Findings{copies: copies, unread: unread}

-- Words

-- The groups, with the paths that start with `base` shortened to what follows it.
fn report(found &[]Copies, base str) -> str:
    if found.len() == 0:
        return 'No duplicates.'
    lines := []str{}
    total := 0
    for found |c|:
        total += c.wasted()
        lines += '%{c.paths.len()} files of %{c.size} bytes:'
        for c.paths |p|:
            lines += '  %{if (p.starts_with(base)) p[base.len()..] else p}'
    lines += '%{total} bytes in copies.'
    return lines.join('\n')

fn (&Unread) text() -> str:
    what := switch self.what:
        case .path |p| => '`%{p}`'
        case .below |root| => 'a directory under `%{root}`'
        case .pair |two| => '`%{two.a}` or `%{two.b}`'
    return 'Could not read %{what}: %{self.err}'

-- Disk

const Piece = 64 * 1024

-- The hash of the contents of the file at `p`, read a piece at a time.
fn hash_file(p str) -> !int:
    file := os.open_file(p)!
    h := Wyhash(0)
    buf := []byte(Piece, 0)
    while:
        n := file.read(buf.span())!
        if n == 0:
            return h.final()
        h.update(buf[0..n])

-- Whether the files at `a` and `b` have the same bytes.
fn same_bytes(a str, b str) -> !bool:
    fa, fb := os.open_file(a)!, os.open_file(b)!
    ba, bb := []byte(Piece, 0), []byte(Piece, 0)
    while:
        na, nb := fa.read_fill(ba.span())!, fb.read_fill(bb.span())!
        if na != nb or ba[0..na] != bb[0..nb]:
            return false
        if na < Piece:
            return true

fn on_disk() -> Contents:
    return {hash: hash_file, same: same_bytes}

-- Adds the files under `root` to `files`. Links are not followed.
fn collect(root str, files &&[]File, unread &&[]Unread):
    dir := os.open_dir(root) !else |err|:
        unread.append({what: Subject.path(root), err: err})
        return
    walker := dir.walk()
    while:
        next := walker.next() !else |err|:
            unread.append({what: Subject.below(root), err: err})
            continue
        e := next ?else break
        if e.kind != .file and e.kind != .unknown:
            continue
        p := root.trim_right('/') + '/' + e.path
        -- `link_info` does not follow a link. An entry can still be a link here, when the file system does not tell
        -- the kind (`.unknown`).
        info := os.link_info(p) !else |err|:
            unread.append({what: Subject.path(p), err: err})
            continue
        if info.kind == .file:
            id := if (info.inode != 0) ?FileId(FileId{info.device, info.inode}) else none
            files.append({path: p, size: info.size, id: id})

-- Program

-- Prints the copies under `roots` and returns whether every file could be read.
fn run(roots []str, min int, base str) -> bool:
    files, unread := []File{}, []Unread{}
    for roots |root|:
        collect(root, &&files, &&unread)
    found := find_copies(&files, min, on_disk())
    for unread + found.unread |u|:
        eprint(u.text())
    print(report(&found.copies, base))
    return unread.len() + found.unread.len() == 0

fn demo() -> !void:
    dir := os.make_temp_dir('dup-finder-')!
    os.create_dir_all(dir + '/photos/2026')!
    os.create_dir_all(dir + '/backup')!
    photo := 'pretend this is a photo, '.repeat(200)
    os.write_file(dir + '/photos/2026/snow.jpg', photo)!
    os.write_file(dir + '/backup/snow.jpg', photo)!
    os.write_file(dir + '/backup/snow copy.jpg', photo)!
    -- The same size as the photo, other bytes.
    os.write_file(dir + '/photos/2026/tree.jpg', photo.replace('photo', 'image'))!
    os.write_file(dir + '/notes.txt', 'remember the milk\n')!
    os.write_file(dir + '/backup/notes.txt', 'remember the milk\n')!
    os.write_file(dir + '/empty.txt', '')!
    os.write_file(dir + '/backup/empty.txt', '')!
    _ = run({dir}, 0, dir + '/')
    os.remove_dir_all(dir)!

fn main() -> !void:
    args := os.parse_args({'min'})
    roots := args.rest[1..]
    if roots.len() == 0:
        demo()!
        return
    min := int.parse(args.get('min') ?else '0') !else -1
    if min < 0:
        eprint('`-min` takes a number of bytes.')
        os.exit(2)
    if !run(roots, min, ''):
        os.exit(1)
