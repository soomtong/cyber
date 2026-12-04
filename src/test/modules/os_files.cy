use os
use t 'test'

-- The file functions of `os` on a directory of their own.
const Root = 'src/test/assets/os_files_tmp'

fn at(name str) -> str:
    return Root + '/' + name

-- The names in `Root`. The directory is closed when this returns, before `clean` removes it (Windows).
fn names() -> ![]str:
    dir := os.open_dir(Root, true)!
    iter := dir.iterator()
    var res []str = {}
    while iter.next(&dir)! |e|:
        res += e.name
    return res

fn clean() -> !void:
    if !os.file_exists(Root):
        return
    for names()! |name|:
        p := at(name)
        if os.file_info(p)!.kind == .directory:
            os.remove_dir(p)!
        else:
            os.remove_file(p)!
    os.remove_dir(Root)!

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
t.eq(error.IsADirectory, os.copy_file(at('dir2'), at('c.txt')).unwrap_error())
t.eq('hello', os.read_file(at('c.txt'))!)

clean()!

--cytest: pass
