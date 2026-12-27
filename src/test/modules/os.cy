use os
use time
use io
use meta
use t 'test'

-- Environment variable tests (work on all platforms)
os.set_env('testfoo', 'testbar')!
t.eq(os.get_env('testfoo').?, 'testbar')
os.unset_env('testfoo')!
t.assert(os.get_env('testfoo') == none)
-- Names and values outside ASCII, and an empty value, which is not a missing one (N-196).
for {'값é', '😀', 'a값😀z', ''} |val|:
    os.set_env('test_이름é', val)!
    t.eq(os.get_env('test_이름é').?, val)
os.unset_env('test_이름é')!
t.assert(os.get_env('test_이름é') == none)

-- access_file()
t.eq(error.NotFound, os.access_file('src/test/assets/missing.txt', os.AccessExists).unwrap_error())
os.access_file('src/test/assets/file.txt', os.AccessExists)!

-- args()
-- Not available from static linking.
res := os.args()
t.eq(res.len() > 0, true)

-- exec()
-- Takes `[]str` and `[&]str`. The args are borrowed, so neither leaks (the runner checks refcounts).
if meta.system() != .windows:
    cmd := []str{'/bin/echo', 'a' + 'b'}
    er := os.exec(cmd)
    t.eq('ab\n', er.out)
    t.eq(0, er.code)
    t.eq('cd\n', os.exec([&]str{'/bin/echo', 'c' + 'd'}).out)

-- create_dir()
if os.file_exists('src/test/assets/tempdir'):
    os.remove_dir('src/test/assets/tempdir')!
os.create_dir('src/test/assets/tempdir')!

dir := os.open_dir('src/test/assets/tempdir')!
t.eq(os.FileKind.directory, dir.info()!.kind)

-- create_file() new file.
rm_res := os.remove_file('src/test/assets/write.txt')
file := os.create_file('src/test/assets/write.txt')!
_ = file.write('foobar')!
t.eq('foobar', os.read_file('src/test/assets/write.txt')!)

-- create_file() no truncate.
file = os.create_file('src/test/assets/write.txt', false)!
t.eq('foobar', os.read_file('src/test/assets/write.txt')!)

-- create_file() truncate.
file = os.create_file('src/test/assets/write.txt', true)!
t.eq('', os.read_file('src/test/assets/write.txt')!)

-- Text and bytes.
os.write_file_bytes('src/test/assets/write.txt', []byte{0x68, 0x69})!
t.eq('hi', os.read_file('src/test/assets/write.txt')!)
t.eq(2, os.read_file_bytes('src/test/assets/write.txt')!.len())
t.eq(0x69, os.read_file_bytes('src/test/assets/write.txt')![1])
os.write_file_bytes('src/test/assets/write.txt', []byte{0xff, 0xfe})!
read_err := 'none'
try:
    _ = os.read_file('src/test/assets/write.txt')!
else |err|:
    read_err = '%{err}'
t.eq('error.Unicode', read_err)
t.eq(2, os.read_file_bytes('src/test/assets/write.txt')!.len())

-- open_dir()
dir = os.open_dir('src/test')!
t.eq(os.FileKind.directory, dir.info()!.kind)

-- open_file()
file = os.open_file('src/test/assets/file.txt', .read)!
t.eq(os.FileKind.file, file.info()!.kind)

-- free() / malloc()
ptr := os.malloc(16)!
t.eq_type(Ptr[void], type.of(ptr))
os.free(ptr)

-- File.read(bytes)
file = os.open_file('src/test/assets/file.txt', .read)!
t.eq('foo', str(file.read(3)!))
t.eq('bar', str(file.read(10)!))
t.eq('', str(file.read(10)!))
-- t.eq(error.InvalidArgument, file.read(-1).unwrapError())
t.eq('', str(file.read(0)!))

-- File.read_all()
file = os.open_file('src/test/assets/file.txt', .read)!
t.eq('foobar', str(file.read_all()!))
t.eq('', str(file.read_all()!))

-- File.close()
file = os.open_file('src/test/assets/file.txt', .read)!
file.close()
t.eq(true, file.is_closed())

-- File.seek()
file = os.open_file('src/test/assets/file.txt', .read)!
file.seek(3)!
t.eq('bar', str(file.read(3)!))
file.seek(-6)!
t.eq('foo', str(file.read(3)!))

-- File.seek_from_end()
file = os.open_file('src/test/assets/file.txt', .read)!
file.seek_from_end(-3)!
t.eq('bar', str(file.read(3)!))
-- t.eq(error.InvalidArgument, file.seek_from_end(1).unwrapError())
file.seek_from_end(-6)!
t.eq('foo', str(file.read(3)!))

-- File.seek_from_start()
file = os.open_file('src/test/assets/file.txt', .read)!
t.eq(error.InvalidArgument, file.seek_from_start(-1).unwrap_error())
file.seek_from_start(3)!
t.eq('bar', str(file.read(3)!))

-- File.write(str) from create
file = os.create_file('src/test/assets/write.txt', true)!
_ = file.write('foobar')!
t.eq('foobar', os.read_file('src/test/assets/write.txt')!)

-- File.write(str) from open
file = os.open_file('src/test/assets/write.txt', .write)!
file.seek_from_end(0)!
_ = file.write('abcxyz')!
t.eq('foobarabcxyz', os.read_file('src/test/assets/write.txt')!)

-- File.write([&]byte) through `Dyn[io.Writer]`. Before F-22 the trait check accepted `write(str)` for this method.
fn emit(w ^Dyn[io.Writer], bytes [&]byte) -> !int:
    return w.write(bytes)
bytes := []byte{49, 50, 51}
t.eq(3, emit(^os.open_file('src/test/assets/write.txt', .write)!, bytes.span())!)
t.eq('123barabcxyz', os.read_file('src/test/assets/write.txt')!)

-- Dir.iterator()
dir = os.open_dir('src/test/assets/dir', true)!
iter := dir.iterator()
entries := Array[os.DirEntry]{}
while iter.next(&dir)! |n|:
    entries << n
t.eq(3, entries.len())
entries.sort(|a, b| a.name.less(b.name))
t.eq('dir2', entries[0].name)
t.eq(os.FileKind.directory, entries[0].kind)
t.eq('file.txt', entries[1].name)
t.eq(os.FileKind.file, entries[1].kind)
t.eq('file2.txt', entries[2].name)
t.eq(os.FileKind.file, entries[2].kind)

-- Dir.walk()
-- A path with `/` written with the separator of the OS.
fn os_path(p str) -> str:
    if meta.system() == .windows:
        return p.replace('/', '\\')
    return p

-- The entries of a walk in the order of the walk. A directory comes before its contents.
fn walk_all(path str) -> os.Error!Array[os.WalkEntry]:
    d := os.open_dir(path)!
    w := d.walk()
    res := Array[os.WalkEntry]{}
    while w.next()! |e|:
        for res |&prev|:
            t.assert(prev.path != e.path)
        res << e
    for 0..res.len() |i|:
        sep := res[i].path.last_index(os_path('/')) ?else continue
        parent := res[i].path[0..sep]
        found := false
        for 0..i |j|:
            if res[j].path == parent:
                t.eq(os.FileKind.directory, res[j].kind)
                found = true
        t.assert(found)
    res.sort(|a, b| a.path.less(b.path))
    return res

walked := walk_all('src/test/assets/dir')!
t.eq(4, walked.len())
t.eq('dir2', walked[0].path)
t.eq('dir2', walked[0].name)
t.eq(os.FileKind.directory, walked[0].kind)
t.eq(os_path('dir2/file.txt'), walked[1].path)
t.eq('file.txt', walked[1].name)
t.eq(os.FileKind.file, walked[1].kind)
t.eq('file.txt', walked[2].path)
t.eq(os.FileKind.file, walked[2].kind)
t.eq('file2.txt', walked[3].path)
t.eq('file2.txt', walked[3].name)

-- Deeper nesting, with an empty directory.
os.create_dir('src/test/assets/walk/empty')!
walked = walk_all('src/test/assets/walk')!
os.remove_dir('src/test/assets/walk/empty')!
t.eq(6, walked.len())
t.eq('a', walked[0].path)
t.eq(os_path('a/b'), walked[1].path)
t.eq(os.FileKind.directory, walked[1].kind)
t.eq(os_path('a/b/deep.txt'), walked[2].path)
t.eq('deep.txt', walked[2].name)
t.eq(os.FileKind.file, walked[2].kind)
t.eq(os_path('a/mid.txt'), walked[3].path)
t.eq('empty', walked[4].path)
t.eq(os.FileKind.directory, walked[4].kind)
t.eq('top.txt', walked[5].path)

-- skip() after a directory leaves out its contents: walk `src/test/assets/walk` (a/b/deep.txt, a/mid.txt,
-- top.txt) without what is under `a`.
fn walk_skipping(path str, skip_dir str) -> os.Error![]str:
    d := os.open_dir(path)!
    w := d.walk()
    var res []str = {}
    while w.next()! |e|:
        res += e.path
        if e.path == skip_dir:
            w.skip()
    res.sort()
    return res
t.eq_slice([]str{'a', 'top.txt'}, walk_skipping('src/test/assets/walk', 'a')!)
t.eq_slice([]str{'a', os_path('a/b'), os_path('a/mid.txt'), 'top.txt'}, walk_skipping('src/test/assets/walk', os_path('a/b'))!)

-- skip() after a file leaves out the rest of its directory: no entry of that directory comes after it. A second
-- skip() in a row, and one before the first entry, do nothing.
fn parent_of(p str) -> str:
    i := p.last_index(os_path('/')) ?else return ''
    return p[0..i]
dir = os.open_dir('src/test/assets/walk')!
w0 := dir.walk()
w0.skip()
var skipped []str = {}
var seen_paths []str = {}
while w0.next()! |e|:
    t.eq(false, skipped.contains(parent_of(e.path)))
    seen_paths += e.path
    if e.kind == .file and e.path != 'top.txt':
        skipped += parent_of(e.path)
        w0.skip()
        w0.skip()
t.assert(seen_paths.contains('a'))
t.assert(seen_paths.contains('top.txt'))

-- The walker has its own handle: closing the directory does not end the walk.
dir = os.open_dir('src/test/assets/walk')!
w := dir.walk()
dir.close()
n := 0
while w.next()! |e|:
    n += 1
t.eq(5, n)
t.assert(w.next()! == none)

-- A walk that stops early closes the directories it holds open.
dir = os.open_dir('src/test/assets/walk')!
for 0..3:
    w = dir.walk()
    _ = w.next()!
    _ = w.next()!

-- A walk of a closed directory returns the error from the first `next`.
dir.close()
w = dir.walk()
t.eq(error.InvalidArgument, w.next().unwrap_error())
t.assert(w.next()! == none)

-- File times as `time.Time`.
os.write_file('src/test/assets/write.txt', 'x')!
info := os.file_info('src/test/assets/write.txt')!
mt := time.unix(info.mtime_sec, info.mtime_nsec)!
t.eq(info.mtime_sec, mt.unix())
t.eq(info.mtime_nsec, mt.subsec_nanos())
age := time.now() - mt
t.eq(true, age < time.minutes(10))
t.eq(true, age > time.minutes(-10))
old := os.file_info('src/test/assets/file.txt')!
t.eq(true, time.unix(old.mtime_sec, old.mtime_nsec)! <= mt)

-- writeFile(str)
if meta.cpu() != 'wasm32':
    s := 'hello'
    os.write_file('test.txt', s)!
    file := os.open_file('test.txt', .read)!
    t.eq('hello', str(file.read_all()!))


-- Standard error names.
if meta.system() == .windows:
    -- An `errno` has no name on Windows. The names come from the Windows codes.
    t.eq(error.Unknown, os.from_errno(2))
    t.eq(error.NotFound, os.from_win32_error(2))
    t.eq(error.NotFound, os.from_win32_error(3))
    t.eq(error.PermissionDenied, os.from_win32_error(5))
    t.eq(error.AlreadyExists, os.from_win32_error(183))
    t.eq(error.InvalidArgument, os.from_win32_error(87))
    t.eq(error.Unknown, os.from_win32_error(99999))
    t.eq(error.Unknown, os.from_win32_error(-1))
    t.eq(error.Unknown, os.from_win32_error(4294967298))
else:
    t.eq(error.NotFound, os.from_errno(2))
    t.eq(error.PermissionDenied, os.from_errno(1))
    t.eq(error.PermissionDenied, os.from_errno(13))
    t.eq(error.AlreadyExists, os.from_errno(17))
    t.eq(error.NotADirectory, os.from_errno(20))
    t.eq(error.InvalidArgument, os.from_errno(22))
    t.eq(error.Unknown, os.from_errno(9999))
    t.eq(error.Unknown, os.from_win32_error(2))
-- A code outside the C type has no name. It does not panic.
t.eq(error.Unknown, os.from_errno(-1))
t.eq(error.Unknown, os.from_errno(4294967298))
t.eq(error.Unknown, os.from_errno(-4294967298))
t.eq(error.Unknown, os.from_errno(0x7fffffff))
t.eq(error.Unknown, os.from_errno(-0x80000000))
t.eq(error.Unknown, os.from_win32_error(-1))
t.eq(error.Unknown, os.from_win32_error(4294967298))
if meta.system() == .macos:
    t.eq(error.DirectoryNotEmpty, os.from_errno(66))
    t.eq(error.TimedOut, os.from_errno(60))
if meta.system() == .linux:
    t.eq(error.DirectoryNotEmpty, os.from_errno(39))
    t.eq(error.TimedOut, os.from_errno(110))
-- num_cpus()
if meta.cpu() != 'wasm32':
    t.assert(os.num_cpus() >= 1)
if meta.system() == .linux:
    -- The CPUs that this process may run on, which the kernel lists as `0-3,8` (N-195).
    allowed := 0
    for os.read_file('/proc/self/status')!.lines() |line|:
        if line.starts_with('Cpus_allowed_list:'):
            for line['Cpus_allowed_list:'.len()..].trim().split(',') |part|:
                ends := part.split('-')
                allowed += int.parse(ends[ends.len() - 1])! - int.parse(ends[0])! + 1
    t.eq(allowed, os.num_cpus())
if meta.cpu() != 'wasm32':
    try:
        os.create_dir('src')!
        t.fail()
    else |err|:
        t.eq(error.AlreadyExists, err)
        -- `EEXIST`, or `ERROR_ALREADY_EXISTS` on Windows.
        if meta.system() == .windows:
            t.eq(183, os.last_os_error())
        else:
            t.eq(17, os.last_os_error())

--cytest: pass