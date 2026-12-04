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
-- Windows reports a directory opened as a file as `PermissionDenied`.
if meta.system() != .windows:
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
if meta.system() != .windows:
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

--cytest: pass
