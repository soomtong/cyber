use meta
use os
use t 'test'

-- The file functions of `os` on a directory of their own.
const Root = 'src/test/assets/os_files_tmp'

fn at(name str) -> str:
    return Root + '/' + name

fn clean() -> !void:
    if os.file_exists(Root):
        os.remove_dir_all(Root)!

clean()!
os.create_dir(Root)!

-- rename() moves a file and replaces one at the destination.
os.write_file(at('a.txt'), 'hello')!
os.rename(at('a.txt'), at('b.txt'))!
t.eq(false, os.file_exists(at('a.txt')))
t.eq('hello', os.read_file(at('b.txt'))!)
os.write_file(at('c.txt'), 'old')!
os.rename(at('b.txt'), at('c.txt'))!
t.eq('hello', os.read_file(at('c.txt'))!)
t.eq(error.NotFound, os.rename(at('none'), at('x')).unwrap_error())

-- set_file_mode(): the bits come back in `mode`. Windows keeps only read-only.
os.write_file(at('m.txt'), 'm')!
os.set_file_mode(at('m.txt'), 0o600)!
if meta.system() != .windows:
    t.eq(0o600, os.file_info(at('m.txt'))!.mode && 0o777)
    os.set_file_mode(at('m.txt'), 0o640)!
    t.eq(0o640, os.file_info(at('m.txt'))!.mode && 0o777)
    -- The file type bits are in `mode` too, and the value is not negative (N-269).
    t.eq(0o100640, os.file_info(at('m.txt'))!.mode)
    os.create_dir(at('mode_dir'))!
    t.eq(0o040000, os.file_info(at('mode_dir'))!.mode && 0o170000)
    os.remove_dir(at('mode_dir'))!
os.set_file_mode(at('m.txt'), 0o444)!
t.eq(0, os.file_info(at('m.txt'))!.mode && 0o222)
-- A file whose only attribute is read-only (`attrib -A`): clearing it leaves no attribute.
if meta.system() == .windows:
    t.eq(0, os.exec({'attrib', '-A', at('m.txt').replace('/', '\\')}).code)
os.set_file_mode(at('m.txt'), 0o644)!
t.eq(0o200, os.file_info(at('m.txt'))!.mode && 0o200)
t.eq(error.InvalidArgument, os.set_file_mode(at('m.txt'), 0o10000).unwrap_error())
t.eq(error.NotFound, os.set_file_mode(at('none'), 0o644).unwrap_error())
-- A read-only file and directory are removed, as POSIX does (Windows clears the attribute first).
os.set_file_mode(at('m.txt'), 0o444)!
os.remove_file(at('m.txt'))!
t.eq(false, os.file_exists(at('m.txt')))
os.create_dir(at('ro_dir'))!
os.write_file(at('ro_dir/f.txt'), 'f')!
os.set_file_mode(at('ro_dir/f.txt'), 0o444)!
os.remove_dir_all(at('ro_dir'))!
t.eq(false, os.file_exists(at('ro_dir')))

-- symlink(), read_link() and link_info(). Windows needs Developer Mode or the privilege to make a link.
os.write_file(at('target.txt'), 'linked')!
can_link := true
os.symlink('target.txt', at('ln')) !else |err|:
    t.eq(true, meta.system() == .windows and err == error.PermissionDenied)
    can_link = false
if can_link:
    os.symlink('nowhere', at('dangling_ln'))!
    t.eq('target.txt', os.read_link(at('ln'))!)
    t.eq('nowhere', os.read_link(at('dangling_ln'))!)
    t.eq('linked', os.read_file(at('ln'))!)
    t.eq(os.FileKind.sym_link, os.link_info(at('ln'))!.kind)
    t.eq(os.FileKind.file, os.file_info(at('ln'))!.kind)
    t.eq(os.FileKind.sym_link, os.link_info(at('dangling_ln'))!.kind)
    t.eq(error.NotFound, os.file_info(at('dangling_ln')).unwrap_error())
    t.eq(os.FileKind.file, os.link_info(at('target.txt'))!.kind)
    t.eq(error.InvalidArgument, os.read_link(at('target.txt')).unwrap_error())
    t.eq(error.AlreadyExists, os.symlink('x', at('ln')).unwrap_error())
    os.create_dir(at('a_dir'))!
    t.eq(error.AlreadyExists, os.symlink('x', at('a_dir')).unwrap_error())
    os.remove_dir(at('a_dir'))!
    t.eq(error.InvalidArgument, os.symlink('', at('empty_ln')).unwrap_error())
    -- set_file_mode() follows the link.
    os.set_file_mode(at('ln'), 0o444)!
    t.eq(0, os.file_info(at('target.txt'))!.mode && 0o222)
    os.set_file_mode(at('ln'), 0o644)!
    t.eq(0o200, os.file_info(at('target.txt'))!.mode && 0o200)
    t.eq(error.NotFound, os.link_info(at('none')).unwrap_error())
    -- A target longer than the first buffer.
    -- Windows writes `/` in a target as `\\`.
    sep := if (meta.system() == .windows) '\\' else '/'
    long := 'd%{sep}'.repeat(300) + 'f'
    os.symlink(long, at('long_ln'))!
    t.eq(long, os.read_link(at('long_ln'))!)
    -- A link to a directory: `remove_dir_all` removes the link, not what it points to.
    os.create_dir(at('ldir'))!
    os.write_file(at('ldir/keep.txt'), 'k')!
    os.symlink('ldir', at('ldir_ln'))!
    t.eq(os.FileKind.directory, os.file_info(at('ldir_ln'))!.kind)
    os.remove_dir_all(at('ldir_ln'))!
    t.eq(true, os.file_exists(at('ldir/keep.txt')))
    os.remove_dir_all(at('ldir'))!
    for {'ln', 'dangling_ln', 'long_ln'} |name|:
        os.remove_file(at(name))!
os.remove_file(at('target.txt'))!

-- inode and device: one file has one pair, two files on one device share the device.
os.write_file(at('h1.txt'), 'h')!
os.write_file(at('h2.txt'), 'h')!
i1, i2 := os.file_info(at('h1.txt'))!, os.file_info(at('h2.txt'))!
t.eq(i1.device, i2.device)
t.assert(i1.inode != i2.inode)
t.assert(i1.inode != 0)
f1 := os.open_file(at('h1.txt'))!
t.eq(i1.inode, f1.info()!.inode)
t.eq(i1.device, f1.info()!.device)
f1.close()
if meta.system() != .windows:
    t.eq(0, os.exec({'ln', at('h1.txt'), at('h3.txt')}).code)
    i3 := os.file_info(at('h3.txt'))!
    t.eq(i1.inode, i3.inode)
    t.eq(i1.device, i3.device)
    os.remove_file(at('h3.txt'))!
os.remove_file(at('h1.txt'))!
os.remove_file(at('h2.txt'))!

-- rename_new() does not replace.
os.write_file(at('n1.txt'), 'one')!
os.write_file(at('n2.txt'), 'two')!
t.eq(error.AlreadyExists, os.rename_new(at('n1.txt'), at('n2.txt')).unwrap_error())
t.eq('one', os.read_file(at('n1.txt'))!)
t.eq('two', os.read_file(at('n2.txt'))!)
os.rename_new(at('n1.txt'), at('n3.txt'))!
t.eq(false, os.file_exists(at('n1.txt')))
t.eq('one', os.read_file(at('n3.txt'))!)
os.create_dir(at('ndir'))!
t.eq(error.AlreadyExists, os.rename_new(at('n3.txt'), at('ndir')).unwrap_error())
t.eq(error.NotFound, os.rename_new(at('none'), at('x')).unwrap_error())
-- A directory onto an empty one, which `rename` replaces outside Windows.
os.create_dir(at('ndir2'))!
t.eq(error.AlreadyExists, os.rename_new(at('ndir2'), at('ndir')).unwrap_error())
os.remove_dir(at('ndir2'))!
os.remove_dir(at('ndir'))!
-- A link that points nowhere is there.
if meta.system() != .windows:
    t.eq(0, os.exec({'ln', '-s', 'nowhere', at('dangling')}).code)
    t.eq(error.AlreadyExists, os.rename_new(at('n3.txt'), at('dangling')).unwrap_error())
    os.remove_file(at('dangling'))!
os.create_dir(at('dir1'))!
os.rename(at('dir1'), at('dir2'))!
t.eq(os.FileKind.directory, os.file_info(at('dir2'))!.kind)
t.eq(false, os.file_exists(at('dir1')))

-- copy_file() copies the contents, and replaces the destination. Before, it panicked on Linux.
os.write_file(at('d.txt'), 'a much longer text that the copy replaces')!
os.copy_file(at('c.txt'), at('d.txt'))!
t.eq('hello', os.read_file(at('d.txt'))!)
t.eq('hello', os.read_file(at('c.txt'))!)
big := '0123456789abcdef'.repeat(10000)
os.write_file(at('big.txt'), big)!
os.copy_file(at('big.txt'), at('big2.txt'))!
t.eq(big, os.read_file(at('big2.txt'))!)
t.eq(error.NotFound, os.copy_file(at('none'), at('x')).unwrap_error())
-- A whole number of buffers (64 KiB), and an empty file.
exact := 'x'.repeat(2 * 64 * 1024)
os.write_file(at('exact.txt'), exact)!
os.copy_file(at('exact.txt'), at('exact2.txt'))!
t.eq(exact, os.read_file(at('exact2.txt'))!)
os.write_file(at('empty.txt'), '')!
os.copy_file(at('empty.txt'), at('d.txt'))!
t.eq('', os.read_file(at('d.txt'))!)
-- The same file at both paths is an error and keeps the file. Before, it emptied the file.
t.eq(error.InvalidArgument, os.copy_file(at('c.txt'), at('c.txt')).unwrap_error())
t.eq(error.InvalidArgument, os.copy_file(at('c.txt'), Root + '/./c.txt').unwrap_error())
t.eq('hello', os.read_file(at('c.txt'))!)
-- A directory is not copied, and the destination is not touched.
t.eq(error.IsADirectory, os.copy_file(at('dir2'), at('c.txt')).unwrap_error())
t.eq('hello', os.read_file(at('c.txt'))!)

clean()!
os.create_dir(Root)!

-- read_dir() lists one directory by name, without what is below it.
for {'b.txt', 'a.txt', 'C.txt', '_.txt'} |name|:
    os.write_file(at(name), name)!
os.create_dir(at('sub'))!
os.write_file(at('sub/inner.txt'), '')!
var listed []str = {}
for os.read_dir(Root)! |e|:
    listed += if (e.kind == .directory) e.name + '/' else e.name
t.eq('C.txt _.txt a.txt b.txt sub/', listed.join(' '))
t.eq('inner.txt', os.read_dir(at('sub'))![0].name)
t.eq(error.NotFound, os.read_dir(at('none')).unwrap_error())
t.eq(error.NotADirectory, os.read_dir(at('a.txt')).unwrap_error())
os.remove_file(at('sub/inner.txt'))!

clean()!
os.create_dir(Root)!

-- append_file() creates the file, then adds at the end.
os.append_file(at('log.txt'), 'one\n')!
os.append_file(at('log.txt'), 'two\n')!
os.append_file_bytes(at('log.txt'), []byte{0x33, 0x0a})!
t.eq('one\ntwo\n3\n', os.read_file(at('log.txt'))!)
-- `.append` writes at the end also after a seek, and with another handle open on the file.
a := os.open_file(at('log.txt'), .append)!
b := os.open_file(at('log.txt'), .append)!
_ = a.write('a\n')!
_ = b.write('b\n')!
a.seek_from_start(0)!
a.write_all('c\n')!
t.eq('one\ntwo\n3\na\nb\nc\n', os.read_file(at('log.txt'))!)
a.close()
b.close()
-- `.write` writes from the start, and needs the file.
w := os.open_file(at('log.txt'), .write)!
_ = w.write('ONE')!
w.close()
t.eq('ONE\ntwo\n3\na\nb\nc\n', os.read_file(at('log.txt'))!)
t.eq(error.NotFound, os.open_file(at('none'), .write).unwrap_error())
t.eq(error.NotFound, os.append_file(at('no/dir.txt'), '').unwrap_error())
t.eq(error.IsADirectory, os.append_file(Root, '').unwrap_error())

clean()!
os.create_dir(Root)!

-- create_dir_all() makes the missing directories, and is done when the directory is there.
os.create_dir_all(at('x/y/z'))!
t.eq(os.FileKind.directory, os.file_info(at('x/y/z'))!.kind)
os.create_dir_all(at('x/y/z'))!
os.create_dir_all(at('x/y/z2/'))!
t.eq(os.FileKind.directory, os.file_info(at('x/y/z2'))!.kind)
os.write_file(at('x/f.txt'), 'f')!
t.eq(error.AlreadyExists, os.create_dir_all(at('x/f.txt')).unwrap_error())
-- Windows tells a file on the path as `NotFound`, so the parent is tried and is there as a file.
if meta.system() != .windows:
    t.eq(error.NotADirectory, os.create_dir_all(at('x/f.txt/sub')).unwrap_error())

-- remove_dir_all() removes the tree, and does not follow links.
os.write_file(at('x/y/z/deep.txt'), 'deep')!
os.create_dir_all(at('keep'))!
os.write_file(at('keep/k.txt'), 'k')!
if meta.system() != .windows:
    t.eq(0, os.exec({'ln', '-s', '../../keep', at('x/y/link')}).code)
    t.eq(0, os.exec({'ln', '-s', 'keep', at('keep_link')}).code)
t.eq(error.NotADirectory, os.remove_dir_all(at('x/f.txt')).unwrap_error())
os.remove_dir_all(at('x'))!
t.eq(false, os.file_exists(at('x')))
t.eq('k', os.read_file(at('keep/k.txt'))!)
if meta.system() != .windows:
    -- A link at the path is removed itself.
    os.remove_dir_all(at('keep_link'))!
    t.eq(false, os.file_exists(at('keep_link')))
    t.eq('k', os.read_file(at('keep/k.txt'))!)
    -- Also with a trailing `/`, which would name the directory behind the link. Before, it removed `keep`.
    t.eq(0, os.exec({'ln', '-s', 'keep', at('keep_link')}).code)
    os.remove_dir_all(at('keep_link/'))!
    t.eq(false, os.file_exists(at('keep_link')))
    t.eq('k', os.read_file(at('keep/k.txt'))!)
-- A root is not removed.
t.eq(error.InvalidArgument, os.remove_dir_all('/').unwrap_error())
t.eq(error.InvalidArgument, os.remove_dir_all('//').unwrap_error())
t.eq(error.NotFound, os.remove_dir_all('').unwrap_error())
t.eq(error.InvalidArgument, os.remove_dir_all('.').unwrap_error())
t.eq(error.InvalidArgument, os.remove_dir_all(at('keep/..')).unwrap_error())
t.eq(error.InvalidArgument, os.remove_dir_all(at('keep/./')).unwrap_error())
t.eq('k', os.read_file(at('keep/k.txt'))!)
t.eq(error.NotFound, os.remove_dir_all(at('x')).unwrap_error())
os.remove_dir_all(Root)!
t.eq(false, os.file_exists(Root))

-- temp_dir() has no trailing separator, and make_temp_dir() makes a new directory in it each time.
tmp := os.temp_dir()
t.assert(tmp.len() > 0)
t.assert(tmp.len() == 1 or !(tmp.ends_with('/') or tmp.ends_with('\\')))
d1 := os.make_temp_dir('cy-os-files-')!
d2 := os.make_temp_dir('cy-os-files-')!
t.assert(d1 != d2)
t.assert(d1.starts_with(tmp))
t.assert(d1.contains('cy-os-files-'))
t.eq(0, os.read_dir(d1)!.len())
if meta.system() != .windows:
    t.eq(0o700, os.file_info(d1)!.mode && 0o777)
t.eq(error.InvalidArgument, os.make_temp_dir('a/b').unwrap_error())
t.eq(error.InvalidArgument, os.make_temp_dir('a\x00b').unwrap_error())

-- cache_dir() follows the platform: `XDG_CACHE_HOME` when it is absolute, then `~/.cache`; `~/Library/Caches` on
-- macOS; `LocalAppData` on Windows. The variables are put back as they were.
saved_home, saved_xdg := os.get_env('HOME'), os.get_env('XDG_CACHE_HOME')
if meta.system() == .linux:
    os.set_env('XDG_CACHE_HOME', '/x/cache/')!
    t.eq('/x/cache', os.cache_dir().?)
    os.set_env('XDG_CACHE_HOME', 'relative')!
    os.set_env('HOME', '/home/ada')!
    t.eq('/home/ada/.cache', os.cache_dir().?)
    os.set_env('HOME', '/')!
    t.eq('/.cache', os.cache_dir().?)
    os.unset_env('HOME')!
    t.eq(true, os.cache_dir() == none)
else meta.system() == .macos:
    os.set_env('HOME', '/Users/ada')!
    t.eq('/Users/ada/Library/Caches', os.cache_dir().?)
    os.set_env('HOME', '/')!
    t.eq('/Library/Caches', os.cache_dir().?)
    -- A relative `HOME` is none, as `home_dir()` says.
    os.set_env('HOME', 'rel')!
    t.eq(true, os.cache_dir() == none)
else meta.system() == .windows:
    t.eq(os.get_env('LocalAppData'), os.cache_dir())
if meta.system() != .windows:
    if saved_home |h|:
        os.set_env('HOME', h)!
    else:
        os.unset_env('HOME')!
    if saved_xdg |x|:
        os.set_env('XDG_CACHE_HOME', x)!
    else:
        os.unset_env('XDG_CACHE_HOME')!

-- set_file_mtime() sets the modification time and keeps the access time.
f := d1 + '/f.txt'
os.write_file(f, 'f')!
before := os.file_info(f)!
os.set_file_mtime(f, 1000000000, 123456789)!
after := os.file_info(f)!
t.eq(1000000000, after.mtime_sec)
-- Windows keeps 100 ns.
t.eq(if (meta.system() == .windows) 123456700 else 123456789, after.mtime_nsec)
t.eq(before.atime_sec, after.atime_sec)
os.set_file_mtime(d1, 2000000000, 0)!
t.eq(2000000000, os.file_info(d1)!.mtime_sec)
t.eq(error.InvalidArgument, os.set_file_mtime(f, 0, -1).unwrap_error())
t.eq(error.NotFound, os.set_file_mtime(d1 + '/none', 0, 0).unwrap_error())
os.remove_dir_all(d1)!
os.remove_dir_all(d2)!
t.eq(false, os.file_exists(d1))

-- hostname and home_dir.
t.assert(os.hostname().len() > 0)
if meta.system() != .windows:
    saved := os.get_env('HOME')
    os.set_env('HOME', '/home/ada/')!
    t.eq('/home/ada', os.home_dir().?)
    os.set_env('HOME', 'rel')!
    t.eq(true, os.home_dir() == none)
    if saved |h|:
        os.set_env('HOME', h)!


--cytest: pass
