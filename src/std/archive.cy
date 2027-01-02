use meta
use os

use time

--| Reads and writes tar and zip archives: tar as it is, packed with gzip (`.tar.gz`, `.tgz`) and, for reading, with
--| zstd (`.tar.zst`) and xz (`.tar.xz`). The files are read and written as streams, so a large archive does not go
--| into memory.
--| ```cy
--| use archive
--|
--| archive.create('backup.tar.gz', {'notes', 'config.toml'})!
--| archive.extract('backup.tar.gz', 'restore')!
--|
--| for archive.list('backup.tar.gz')! |e|:
--|     print('%{e.name} %{e.size}')
--| ```
--| `extract` refuses what would reach outside its directory: an absolute name, a `..` part, a path through a link,
--| and a link whose target is outside (`error.UnsafePath`). It also holds the unpacked size and the number of entries
--| to limits (`error.TooBig`), so that a small archive cannot fill the disk.
--| Similar functions are in Python's `tarfile`, `zipfile` and `shutil.unpack_archive`, Go's `archive/tar` and
--| `archive/zip`, and Rust's `tar` and `zip` crates.

--| The formats. Only `tar`, `tar_gz` and `zip` can be written.
type Format enum:
    case tar
    case tar_gz
    case tar_zst
    case tar_xz
    case zip

--| The kinds of entries.
type Kind enum:
    case file
    case dir
    case symlink
    --| A tar entry that names an earlier file (`link`). `extract` copies that file.
    case hardlink
    --| A device, a FIFO or a kind that is not known. `extract` skips it.
    case other

--| The errors of archives, besides those of `os.Error`.
type ArchiveError error:
    --| The file is not an archive, or it is cut short or damaged.
    case InvalidArchive
    --| An entry would be written outside the directory of `extract`.
    case UnsafePath
    --| A limit was passed: the size or the number of entries of `extract`, the size of `Reader.read`, or the 4 GiB of
    --| a zip that is written.
    case TooBig

type Error = os.Error || ArchiveError

--| An entry of an archive.
type Entry:
    --| The name with `/` between its parts, as the archive holds it. A directory may end with `/`.
    name str
    kind Kind
    --| The size of the content of a file. 0 for other kinds.
    size int
    --| The permission bits, such as `0o644`.
    mode int
    --| The modification time, in seconds since the UNIX epoch.
    mtime int
    --| The target of a `symlink` or `hardlink`, else `''`.
    link str

--| What `extract` does with the symbolic links of an archive.
type Links enum:
    --| Makes a link whose target stays inside the directory, and fails with `error.UnsafePath` for another.
    case inside
    --| Skips every link.
    case skip

type ExtractOptions:
    --| The most bytes that the files of the archive can hold together: 4 GiB.
    max_size int = 1 << 32
    --| The most entries.
    max_entries int = 100000
    --| Links are always skipped on Windows, where making one needs a privilege.
    links Links = .inside

type CreateOptions:
    --| The format. By default it follows the name: `.tar`, `.tar.gz` or `.tgz`, `.zip`.
    format ?Format = none
    --| A directory that the paths are relative to. The names in the archive do not hold it.
    base str = ''
    --| The level of gzip and zip, from 1 to 9.
    level int = 6
    --| A modification time, in seconds since the UNIX epoch, for every entry, so that the same files give the same
    --| archive. By default each file keeps its own.
    mtime ?int = none

--| The most bytes that `Reader.read` returns: 1 GiB.
const ReadMax = 1 << 30

--| The most bytes that `Reader.read_part` returns.
const PartMax = 1 << 20

--| Opens an archive to read its entries one at a time. The format is found from the first bytes of the file.
--| ```cy
--| r := archive.open('site.zip')!
--| while r.next()! |e|:
--|     if e.name == 'VERSION':
--|         print(str(r.read()!))
--| ```
fn open(src str) -> Error!Reader:
    return open_limited(src, ExtractOptions{}.max_size)

-fn open_limited(src str, limit int) -> Error!Reader:
    id := _open(src, limit)
    if id < 0:
        return archive_error(-id)
    return Reader{id: id}

--| Returns the entries of an archive. More than 100000 entries (`ExtractOptions.max_entries`), or more than 64 MiB of
--| names and link targets together, is `error.TooBig`.
fn list(src str) -> Error![]Entry:
    r := open(src)!
    res := []Entry{}
    var names int = 0
    while r.next()! |e|:
        names += e.name.len() + e.link.len()
        if res.len() >= ExtractOptions{}.max_entries or names > ListNamesMax:
            return error.TooBig
        res += e
    return res

--| The most bytes of names and link targets that `list` keeps.
const ListNamesMax = 64 << 20

--| Unpacks an archive into the directory `dest`, which is made when it is missing. See `extract(src, dest, opts)`.
fn extract(src str, dest str) -> Error!void:
    return extract(src, dest, ExtractOptions{})

--| Unpacks an archive into the directory `dest`, which is made when it is missing.
--| - A name is taken relative to `dest`, without a `./` at its start. An absolute name, a drive (`C:`), a `\`, a NUL
--|   and a `..` part are `error.UnsafePath`.
--| - Nothing is written through a link: a directory of the path that is a link is `error.UnsafePath`, and a file or
--|   link that is already at the path is replaced. A directory at the path of a file is `error.IsADirectory`.
--| - A link is made only when its target, taken from its directory, stays inside `dest` (`opts.links`). A hard link
--|   copies a file that was unpacked before it.
--| - A file keeps its permission bits, without setuid, setgid and sticky, and with read and write for its owner, and
--|   its modification time. A directory gets the default permissions. Owners are not set.
--| - More than `opts.max_size` bytes of files, or more than `opts.max_entries` entries, is `error.TooBig`. A file
--|   that is not the size that its entry says is `error.InvalidArchive`.
--| - An entry that fails stops the unpacking, and the entries before it stay.
fn extract(src str, dest str, opts ExtractOptions) -> Error!void:
    if opts.max_size < 0 or opts.max_entries < 0:
        return error.InvalidArgument
    os.create_dir_all(dest)!
    r := open_limited(src, opts.max_size)!
    var total int = 0
    var count int = 0
    -- Directories under `dest` that were seen to be directories, not links.
    var dirs Map[str, bool] = {}
    -- The files that were unpacked, for hard links.
    var files Map[str, bool] = {}
    while r.next()! |e|:
        count += 1
        if count > opts.max_entries:
            return error.TooBig
        name := safe_name(e.name)!
        if name.len() == 0:
            continue
        place := dest + '/' + name
        switch e.kind:
            case .dir:
                make_dirs(dest, name, &&dirs)!
            case .file:
                if e.size > opts.max_size - total:
                    return error.TooBig
                total += e.size
                make_parents(dest, name, &&dirs)!
                clear_place(place)!
                fail := _save(r.id, place, (e.mode && 0o777) || 0o600, e.mtime)
                if fail != 0:
                    return archive_error(fail)
                files[name] = true
            case .symlink:
                if opts.links == .skip or meta.system() == .windows:
                    continue
                make_parents(dest, name, &&dirs)!
                check_link(dest, name, e.link)!
                clear_place(place)!
                os.symlink(e.link, place)!
                if files.contains(name):
                    files.remove(name)
            case .hardlink:
                from := safe_name(e.link)!
                if from == name:
                    continue
                if !files.contains(from):
                    return error.UnsafePath
                -- On a file system that ignores case, a later entry can have put a link in its place.
                info := os.link_info(dest + '/' + from)!
                if info.kind != .file:
                    return error.UnsafePath
                if info.size > opts.max_size - total:
                    return error.TooBig
                total += info.size
                make_parents(dest, name, &&dirs)!
                clear_place(place)!
                os.copy_file(dest + '/' + from, place)!
                files[name] = true
            case .other:
                continue

--| Writes an archive of `paths` to `dest`. See `create(dest, paths, opts)`.
fn create(dest str, paths AsSpan[str]) -> Error!void:
    return create(dest, paths, CreateOptions{})

--| Writes an archive of `paths` to `dest`, replacing a file there. A directory is added with what is under it, in the
--| order of the names, so the same files give the same archive. See `Writer.add_path`. A failure removes `dest`.
fn create(dest str, paths AsSpan[str], opts CreateOptions) -> Error!void:
    w := writer(dest, opts)!
    for paths |p|:
        w.add_path(p)!
    w.finish()!

--| Creates an archive to write, in the format that its name says. See `writer(dest, opts)`.
fn writer(dest str) -> Error!Writer:
    return writer(dest, CreateOptions{})

--| Creates an archive to write at `dest`, replacing a file there. The entries are added with the methods of `Writer`,
--| and `finish` ends it. A `Writer` that goes away before `finish` removes its file.
--| ```cy
--| w := archive.writer('release.zip')!
--| w.add_path('build/app', 'app')!
--| w.add_bytes('VERSION', '1.4.0\n')!
--| w.finish()!
--| ```
--| A name that says no format, and `.tar.zst` or `.tar.xz`, is `error.InvalidArgument` without `opts.format`. Only
--| `tar`, `tar_gz` and `zip` are written: another format is `error.Unsupported`.
fn writer(dest str, opts CreateOptions) -> Error!Writer:
    format := opts.format ?else format_of(dest) ?else return error.InvalidArgument
    if opts.level < 1 or opts.level > 9:
        return error.InvalidArgument
    id := _create(dest, format_code(format), opts.level)
    if id < 0:
        return archive_error(-id)
    w := Writer{id: id, base: opts.base, mtime: opts.mtime}
    -- The archive is not added to itself.
    info := os.file_info(dest) !else |err|:
        return err
    w.self_inode = info.inode
    w.self_device = info.device
    return w

-fn format_of(name str) -> ?Format:
    low := name.lower()
    if low.ends_with('.tar'):
        return .tar
    if low.ends_with('.tar.gz') or low.ends_with('.tgz'):
        return .tar_gz
    if low.ends_with('.zip'):
        return .zip
    return none

-fn format_code(f Format) -> int:
    switch f:
        case .tar: return 0
        case .tar_gz: return 1
        case .tar_zst: return 2
        case .tar_xz: return 3
        case .zip: return 4

--| An archive that is read, from `open`.
type Reader:
    with NoCopy
    -id int

fn (&Reader) @deinit():
    _free(self.id)

--| The format, found from the first bytes of the file.
fn (&Reader) format() -> Format:
    switch _format(self.id):
        case 0: return .tar
        case 1: return .tar_gz
        case 2: return .tar_zst
        case 3: return .tar_xz
        else: return .zip

--| Returns the next entry, or `none` after the last. The content of the entry before is skipped when it was not read.
--| A zip gives its entries in the order of its central directory.
fn (&Reader) next() -> Error!?Entry:
    raw := _next(self.id)
    if raw.fail != 0:
        return archive_error(raw.fail)
    kind := switch raw.kind:
        case 0 => return none
        case 1 => Kind.file
        case 2 => Kind.dir
        case 3 => Kind.symlink
        case 4 => Kind.hardlink
        else => Kind.other
    return Entry{name: raw.name, kind: kind, size: raw.size, mode: raw.mode, mtime: raw.mtime, link: raw.link}

--| Returns the rest of the content of the current entry. More than 1 GiB is `error.TooBig`: read a large file with
--| `read_part`.
fn (&Reader) read() -> Error![]byte:
    res := []byte{}
    var part []byte = self.read_part()!
    while part.len() > 0:
        if res.len() + part.len() > ReadMax:
            return error.TooBig
        res += part
        part = self.read_part()!
    return res

--| Returns the next part of the content of the current entry, at most 1 MiB, or an empty slice at its end.
fn (&Reader) read_part() -> Error![]byte:
    raw := _read(self.id, PartMax)
    if raw.fail != 0:
        return archive_error(raw.fail)
    return raw.data

--| An archive that is written, from `writer`.
type Writer:
    with NoCopy
    -id int
    -base str
    -mtime ?int
    -self_inode int = -1
    -self_device int = -1

fn (&Writer) @deinit():
    _free(self.id)

--| Adds the file, directory or link at `path` under its own name: the path without a `/` or `./` at its start.
--| See `add_path(path, name)`.
fn (&Writer) add_path(p str) -> Error!void:
    return self.add_path(p, p)

--| Adds the file, directory or link at `path` as `name`. `path` is taken relative to the `base` of the options.
--| - A directory is added with what is under it, in the order of the names.
--| - A tar keeps a symbolic link as a link. A zip holds the file that it points to, and an empty directory for a
--|   link to a directory.
--| - The archive itself, a device, a FIFO and a socket are skipped.
--| - A name with a `..` part is `error.InvalidArgument`, since `extract` would refuse it.
fn (&Writer) add_path(p str, name str) -> Error!void:
    entry := entry_name(name)!
    full := if (self.base.len() > 0) self.base + '/' + p else p
    return self.add_tree(full, entry)

-fn (&Writer) add_tree(full str, name str) -> Error!void:
    info := os.link_info(full)!
    if info.inode == self.self_inode and info.device == self.self_device and self.self_inode > 0:
        return
    mtime := self.mtime ?else info.mtime_sec
    mode := int(info.mode) && 0o7777
    switch info.kind:
        case .directory:
            if name.len() > 0:
                self.add_raw(2, name, '', mode, mtime)!
            names := []str{}
            for os.read_dir(full)! |e|:
                names += e.name
            names.sort()
            for names |n|:
                child := if (name.len() > 0) name + '/' + n else n
                self.add_tree(full + '/' + n, child)!
        case .sym_link:
            if name.len() == 0:
                return error.InvalidArgument
            if self.format() != .zip:
                self.add_raw(3, name, os.read_link(full)!, 0o777, mtime)!
                return
            -- A link to nothing is skipped.
            target := os.file_info(full) !else |err|:
                if err == error.NotFound:
                    return
                return err
            if target.kind == .directory:
                self.add_raw(2, name, '', int(target.mode) && 0o7777, mtime)!
            else target.kind == .file:
                self.add_raw(1, name, full, int(target.mode) && 0o7777, mtime)!
        case .file:
            if name.len() == 0:
                return error.InvalidArgument
            self.add_raw(1, name, full, mode, mtime)!
        else:
            return

--| Adds a file named `name` that holds `data`, with the permissions `0o644`.
fn (&Writer) add_bytes(name str, data str) -> Error!void:
    return self.add_bytes(name, data.span(), 0o644)

--| Adds a file named `name` that holds `data`, with the permissions `0o644`.
fn (&Writer) add_bytes(name str, data [&const]byte) -> Error!void:
    return self.add_bytes(name, data, 0o644)

--| Adds a file named `name` that holds `data`, with the permission bits `mode`, such as `0o755`.
fn (&Writer) add_bytes(name str, data [&const]byte, mode int) -> Error!void:
    entry := entry_name(name)!
    if entry.len() == 0:
        return error.InvalidArgument
    fail := _add(self.id, 6, entry, '', data, mode && 0o7777, self.mtime ?else now_sec())
    if fail != 0:
        return archive_error(fail)

--| Adds an empty directory named `name`.
fn (&Writer) add_dir(name str) -> Error!void:
    entry := entry_name(name)!
    if entry.len() == 0:
        return error.InvalidArgument
    return self.add_raw(2, entry, "", 0o755, self.mtime ?else now_sec())

--| Writes the end of the archive and closes its file. The `Writer` takes no more entries after it. After an `add_*`
--| that failed while it wrote an entry, `finish` and the other `add_*` return that error, and the file is removed
--| when the `Writer` goes away.
fn (&Writer) finish() -> Error!void:
    fail := _finish(self.id)
    if fail != 0:
        return archive_error(fail)

--| The format that is written.
fn (&Writer) format() -> Format:
    switch _format(self.id):
        case 0: return .tar
        case 1: return .tar_gz
        else: return .zip

-fn (&Writer) add_raw(kind int, name str, src str, mode int, mtime int) -> Error!void:
    fail := _add(self.id, kind, name, src, []byte{}.span(), mode, mtime)
    if fail != 0:
        return archive_error(fail)

-fn now_sec() -> int:
    return time.now().unix()

-- The name of an entry to write: `/` between its parts, without a `/` or `./` at its start. `..` is refused.
-fn entry_name(name str) -> Error!str:
    var n str = name
    if meta.system() == .windows:
        n = n.replace('\\', '/')
    parts := []str{}
    for n.split('/') |part|:
        if part.len() == 0 or part == '.':
            continue
        if part == '..' or part.contains('\x00'):
            return error.InvalidArgument
        parts += part
    return parts.join('/')

-- The name of an entry to unpack, relative to the directory. `''` is the directory itself.
-fn safe_name(name str) -> Error!str:
    if name.contains('\x00') or name.contains('\\') or name.starts_with('/'):
        return error.UnsafePath
    if name.len() >= 2 and name[1] == ':':
        return error.UnsafePath
    parts := []str{}
    for name.split('/') |part|:
        if part.len() == 0 or part == '.':
            continue
        if part == '..':
            return error.UnsafePath
        if meta.system() == .windows and !windows_part_ok(part):
            return error.UnsafePath
        parts += part
    return parts.join('/')

-- A part of a name that Windows takes as it is: no `:` (a stream of another file), no reserved device name, and no
-- `.` or space at its end, which Windows drops.
-fn windows_part_ok(part str) -> bool:
    if part.contains(':') or part.ends_with('.') or part.ends_with(' '):
        return false
    for {'<', '>', '"', '|', '?', '*'} |c|:
        if part.contains(c):
            return false
    var base str = part
    if part.index('.') |i|:
        base = part[..i]
    up := base.upper()
    if up == 'CON' or up == 'PRN' or up == 'AUX' or up == 'NUL':
        return false
    if up.len() == 4 and (up.starts_with('COM') or up.starts_with('LPT')) and up[3] >= '1' and up[3] <= '9':
        return false
    return true

-- Makes the directories above `name` under `dest`. One that is a link is refused.
-fn make_parents(dest str, name str, dirs &&Map[str, bool]) -> Error!void:
    if name.last_index('/') |i|:
        make_dirs(dest, name[..i], dirs)!

-- Makes the directory `name` under `dest` and those above it. One that is a link is refused.
-fn make_dirs(dest str, name str, dirs &&Map[str, bool]) -> Error!void:
    var at str = ''
    for name.split('/') |part|:
        at = if (at.len() == 0) part else at + '/' + part
        if dirs.contains(at):
            continue
        p := dest + '/' + at
        info := os.link_info(p) !else |err|:
            if err != error.NotFound:
                return err
            os.create_dir(p)!
            dirs[at] = true
            continue
        if info.kind == .sym_link:
            return error.UnsafePath
        if info.kind != .directory:
            return error.NotADirectory
        dirs[at] = true

-- Removes a file or link at `p`, which an entry replaces. A directory stays, and is `error.IsADirectory`.
-fn clear_place(p str) -> Error!void:
    info := os.link_info(p) !else |err|:
        if err == error.NotFound:
            return
        return err
    if info.kind == .directory:
        return error.IsADirectory
    os.remove_file(p)!

-- Checks that the target of the link `name` stays under `dest`. The target is taken from the directory of the link.
-- Each part that a `..` leaves must be a directory, not a link: after a link, `..` would go up from where the link
-- points.
-fn check_link(dest str, name str, target str) -> Error!void:
    if target.len() == 0 or target.contains('\x00') or target.contains('\\') or target.starts_with('/'):
        return error.UnsafePath
    if target.len() >= 2 and target[1] == ':':
        return error.UnsafePath
    parts := []str{}
    if name.last_index('/') |i|:
        for name[..i].split('/') |part|:
            parts += part
    for target.split('/') |part|:
        if part.len() == 0 or part == '.':
            continue
        if part == '..':
            if parts.len() == 0:
                return error.UnsafePath
            info := os.link_info(dest + '/' + parts.join('/')) !else |err|:
                if err == error.NotFound:
                    return error.UnsafePath
                return err
            if info.kind != .directory:
                return error.UnsafePath
            parts.remove(parts.len() - 1)
            continue
        parts += part

-- `fail` is the `Fail` of `archive.zig`.
-fn archive_error(fail int) -> Error:
    switch fail:
        case 1: return error.NotFound
        case 2: return error.PermissionDenied
        case 3: return error.AlreadyExists
        case 4: return error.NotADirectory
        case 5: return error.IsADirectory
        case 6: return error.NoSpace
        case 7: return error.NameTooLong
        case 8: return error.ReadOnly
        case 9: return error.OutOfMemory
        case 10: return error.InvalidArgument
        case 11: return error.Unsupported
        case 13: return error.InvalidArchive
        case 14: return error.TooBig
        else: return error.Unknown

-type RawEntry:
    name  str
    link  str
    kind  int
    size  int
    mode  int
    mtime int
    fail  int

-type RawBytes:
    data []byte
    fail int

#[bind] -fn _open(path str, limit int) -> int
#[bind] -fn _format(id int) -> int
#[bind] -fn _next(id int) -> RawEntry
#[bind] -fn _read(id int, max int) -> RawBytes
#[bind] -fn _save(id int, path str, mode int, mtime int) -> int
#[bind] -fn _create(path str, format int, level int) -> int
#[bind] -fn _add(id int, kind int, name str, src str, data [&const]byte, mode int, mtime int) -> int
#[bind] -fn _finish(id int) -> int
#[bind] -fn _free(id int)
