-- Finds files with the same contents under the given directories, like `fdupes`. Only files of one size can be the
-- same, so it groups by size first and reads only the files that share a size. It hashes those in pieces, without
-- holding a whole file in memory. Then it compares the bytes of the files whose hashes agree, so that a collision of
-- the 64-bit hash cannot join two different files. The groups come out with the most wasted space first. A file that
-- cannot be read is reported and left out, and the exit code is then 1.
--   cyber examples/dup_finder.cy ~/Downloads ~/Desktop
--   cyber examples/dup_finder.cy -min=1048576 photos
--   cyber examples/dup_finder.cy
-- Without arguments it looks in a temporary directory with a few files.
use os

const Piece = 64 * 1024

-- One file, whatever its names: `inode` is unique only on one device.
type FileId(device int, inode int)

type Finder:
    -- The smallest size of a file to look at, in bytes. Empty files are never copies.
    min    int
    seen   Set[FileId]
    errors int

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

fn (&&Finder) failed(what str, err error):
    eprint('Could not read %{what}: %{err}')
    self.errors += 1

-- The files under `roots`, grouped by their size in bytes. Links are not followed. A file with more than one name (a
-- hard link) counts once, under the first name that is found: its other names take no space.
fn (&&Finder) by_size(roots &[]str) -> Map[int, []str]:
    sizes := Map[int, []str]{}
    for roots |root|:
        dir := os.open_dir(root) !else |err|:
            self.failed('`%{root}`', err)
            continue
        walker := dir.walk()
        while:
            next := walker.next() !else |err|:
                self.failed('a directory under `%{root}`', err)
                continue
            e := next ?else break
            if e.kind != .file and e.kind != .unknown:
                continue
            p := root.trim_right('/') + '/' + e.path
            -- `link_info` does not follow a link. An entry can still be a link here, when the file system does not tell
            -- the kind (`.unknown`).
            info := os.link_info(p) !else |err|:
                self.failed('`%{p}`', err)
                continue
            if info.kind != .file or info.size == 0 or info.size < self.min:
                continue
            -- Windows gives no inode for a file it cannot open, and then hard links count as copies.
            if info.inode != 0:
                id := FileId{info.device, info.inode}
                if self.seen.contains(id):
                    continue
                self.seen.add(id)
            sizes.get_or_put(info.size, {}).append(p)
    return sizes

-- The groups of files with the same contents among `paths`, which are files of one size.
fn (&&Finder) same_contents(paths &[]str) -> [][]str:
    by_hash := Map[int, []str]{}
    for paths |p|:
        h := hash_file(p) !else |err|:
            self.failed('`%{p}`', err)
            continue
        by_hash.get_or_put(h, {}).append(p)
    var groups [][]str = {}
    for by_hash |entry|:
        -- Files of one hash that are not the same go on to groups of their own.
        var rest []str = entry.value
        while rest.len() > 1:
            first := rest[0]
            var group []str = {first}
            var others []str = {}
            for rest[1..] |p|:
                same := same_bytes(first, p) !else |err|:
                    self.failed('`%{first}` or `%{p}`', err)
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

type Dups:
    size  int
    paths []str

fn (&Dups) wasted() -> int:
    return self.size * (self.paths.len() - 1)

fn (&&Finder) find(roots &[]str) -> []Dups:
    var found []Dups = {}
    for self.by_size(roots) |entry|:
        if entry.value.len() < 2:
            continue
        for self.same_contents(&entry.value) |group|:
            found += Dups{size: entry.key, paths: group}
    -- The most wasted space first, and the first path to break a tie, so that the order does not follow the map.
    found.sort(|a, b| a.wasted() > b.wasted() or (a.wasted() == b.wasted() and a.paths[0] < b.paths[0]))
    return found

-- Prints the groups, with the paths that start with `base` shortened to what follows it.
fn show(found &[]Dups, base str):
    if found.len() == 0:
        print('No duplicates.')
        return
    total := 0
    for found |&d|:
        total += d.wasted()
        print('%{d.paths.len()} files of %{d.size} bytes:')
        for d.paths |p|:
            print('  %{if (p.starts_with(base)) p[base.len()..] else p}')
    print('%{total} bytes in copies.')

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
    finder := Finder{min: 0, seen: {}, errors: 0}
    show(&finder.find(&[]str{dir}), dir + '/')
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
    finder := Finder{min: min, seen: {}, errors: 0}
    show(&finder.find(&roots), '')
    if finder.errors > 0:
        os.exit(1)
