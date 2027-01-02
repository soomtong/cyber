use t 'test'
use archive
use meta
use os

root := os.make_temp_dir('cy-archive')!
src := root + '/src'
os.create_dir_all(src + '/sub/deep')!
os.write_file(src + '/a.txt', 'hello\n')!
os.write_file(src + '/run.sh', '#!/bin/sh\necho hi\n')!
if meta.system() != .windows:
    os.cmd({'chmod', '755', src + '/run.sh'}).run()!
var big []byte = {}
for 0..300000 |i|:
    big += byte((i * 7919) % 251)
os.write_file_bytes(src + '/sub/big.bin', big)!
long := 'n'.repeat(120)
os.write_file(src + '/sub/deep/' + long, 'deep\n')!

-- Round trips in the three formats that are written. The names follow `base`, and a name longer than 100 bytes
-- fits in a tar.
for {'t.tar', 't.tar.gz', 't.tgz', 't.zip'} |f|:
    file := root + '/' + f
    archive.create(file, {'src'}, {base: root, mtime: 1700000000})!
    names := []str{}
    for archive.list(file)! |e|:
        names += e.name
        t.eq(1700000000, e.mtime)
    t.eq(true, names.contains('src/sub/deep/' + long))
    out := root + '/out-' + f
    archive.extract(file, out)!
    t.eq('hello\n', os.read_file(out + '/src/a.txt')!)
    t.eq(big, os.read_file_bytes(out + '/src/sub/big.bin')!)
    t.eq('deep\n', os.read_file(out + '/src/sub/deep/' + long)!)
    t.eq(1700000000, os.file_info(out + '/src/a.txt')!.mtime_sec)
    #if meta.system() != .windows:
        t.eq(0o755, int(os.file_info(out + '/src/run.sh')!.mode) && 0o777)

-- The format by the name, and by the first bytes when read.
t.eq(archive.Format.tar_gz, archive.open(root + '/t.tgz')!.format())
t.eq(archive.Format.zip, archive.open(root + '/t.zip')!.format())
t.eq(error.InvalidArgument, archive.writer(root + '/x.rar').unwrap_error())
t.eq(error.InvalidArgument, archive.writer(root + '/x.tar.xz').unwrap_error())
t.eq(error.Unsupported, archive.writer(root + '/x.bin', {format: .tar_xz}).unwrap_error())
t.eq(error.InvalidArgument, archive.writer(root + '/x.tar', {level: 0}).unwrap_error())

-- Reading entries one at a time: the content of an entry that is not read is skipped.
for {'t.tar.gz', 't.zip'} |f|:
    r := archive.open(root + '/' + f)!
    var seen int = 0
    while r.next()! |e|:
        if e.name == 'src/sub/big.bin':
            t.eq(300000, e.size)
            t.eq(archive.Kind.file, e.kind)
            first := r.read_part()!
            t.eq(big[0..first.len()], first)
            seen += 1
        if e.name == 'src/a.txt':
            t.eq('hello\n', str(r.read()!))
            t.eq(0, r.read()!.len())
            seen += 1
    t.eq(2, seen)
    t.eq(true, r.next()! == none)

-- A writer: bytes, a directory, a mode, and a name under another name.
w := archive.writer(root + '/w.zip', {mtime: 0})!
w.add_bytes('VERSION', '1.0\n')!
w.add_bytes('bin/tool', '#!/bin/sh\n'.to_bytes(), 0o755)!
w.add_dir('empty')!
w.add_path(src + '/a.txt', 'docs/readme.txt')!
t.eq(error.InvalidArgument, w.add_bytes('../up', 'x').unwrap_error())
t.eq(error.InvalidArgument, w.add_bytes('./', 'x').unwrap_error())
w.finish()!
ws := archive.list(root + '/w.zip')!
t.eq(4, ws.len())
t.eq('VERSION', ws[0].name)
t.eq(0o755, ws[1].mode)
t.eq(archive.Kind.dir, ws[2].kind)
t.eq('docs/readme.txt', ws[3].name)
t.eq(6, ws[3].size)

-- A writer that goes away before `finish` leaves no file.
if true:
    gone := archive.writer(root + '/gone.tar')!
    gone.add_bytes('a', 'b')!
t.eq(false, os.file_exists(root + '/gone.tar'))

-- The archive is not added to itself.
archive.create(src + '/self.tar', {'.'}, {base: src})!
for archive.list(src + '/self.tar')! |e|:
    t.eq(false, e.name.contains('self.tar'))
os.remove_file(src + '/self.tar')!

-- Links: a tar keeps them, and `extract` makes those that stay inside.
if meta.system() != .windows:
    os.symlink('../a.txt', src + '/sub/link')!
    archive.create(root + '/l.tar', {'src'}, {base: root})!
    os.remove_file(src + '/sub/link')!
    var link_seen bool = false
    for archive.list(root + '/l.tar')! |e|:
        if e.name == 'src/sub/link':
            t.eq(archive.Kind.symlink, e.kind)
            t.eq('../a.txt', e.link)
            link_seen = true
    t.eq(true, link_seen)
    archive.extract(root + '/l.tar', root + '/out-l')!
    t.eq('../a.txt', os.read_link(root + '/out-l/src/sub/link')!)
    archive.extract(root + '/l.tar', root + '/out-l2', {links: .skip})!
    t.eq(false, os.file_exists(root + '/out-l2/src/sub/link'))

-- Unsafe archives, made block by block since the writer refuses them.
if meta.system() != .windows:
    bad := root + '/bad.tar'
    unsafe := {'../evil', '/abs/evil', 'a/../../evil', 'C:/evil', 'a\\b'}
    for unsafe |name|:
        os.write_file_bytes(bad, tar({entry(name, '0', 'x', '')}))!
        t.eq(error.UnsafePath, archive.extract(bad, root + '/u').unwrap_error())
    -- A link whose target is outside, absolute, or reached through another link.
    for {'../../x', '/etc', 'sub/../../x'} |target|:
        os.write_file_bytes(bad, tar({entry('l', '2', '', target)}))!
        t.eq(error.UnsafePath, archive.extract(bad, root + '/u').unwrap_error())
    os.write_file_bytes(bad, tar({entry('top', '2', '', '.'), entry('out', '2', '', 'top/..')}))!
    t.eq(error.UnsafePath, archive.extract(bad, root + '/u2').unwrap_error())
    -- A file written through a link of the archive.
    os.write_file_bytes(bad, tar({entry('d', '2', '', '.'), entry('d/f', '0', 'x', '')}))!
    t.eq(error.UnsafePath, archive.extract(bad, root + '/u3').unwrap_error())
    -- A file replaces a link in its place, and does not follow it.
    os.create_dir_all(root + '/u4')!
    os.write_file(root + '/outside.txt', 'keep')!
    os.symlink(root + '/outside.txt', root + '/u4/f')!
    os.write_file_bytes(bad, tar({entry('f', '0', 'new', '')}))!
    archive.extract(bad, root + '/u4')!
    t.eq('keep', os.read_file(root + '/outside.txt')!)
    t.eq('new', os.read_file(root + '/u4/f')!)
    -- A hard link only to a file unpacked before it.
    os.write_file_bytes(bad, tar({entry('h', '1', '', '../outside.txt')}))!
    t.eq(error.UnsafePath, archive.extract(bad, root + '/u5').unwrap_error())
    os.write_file_bytes(bad, tar({entry('f', '0', 'data', ''), entry('h', '1', '', 'f')}))!
    archive.extract(bad, root + '/u6')!
    t.eq('data', os.read_file(root + '/u6/h')!)
    -- setuid and setgid are dropped.
    os.write_file_bytes(bad, tar({entry_mode('s', '0', 'x', '', 0o6755)}))!
    archive.extract(bad, root + '/u7')!
    t.eq(0o755, int(os.file_info(root + '/u7/s')!.mode) && 0o7777)
    -- Devices and FIFOs are skipped. A `./` at the start is dropped.
    os.write_file_bytes(bad, tar({entry('fifo', '6', '', ''), entry('./ok', '0', 'y', '')}))!
    archive.extract(bad, root + '/u8')!
    t.eq(false, os.file_exists(root + '/u8/fifo'))
    t.eq('y', os.read_file(root + '/u8/ok')!)

-- Sizes past any disk are refused, not added up with an overflow: in a global header, in a pax size, and in a file
-- after another.
huge := []byte{0x80, 0, 0, 0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff}
os.write_file_bytes(root + '/huge.tar', tar({with_size(entry('g', 'g', '', ''), huge), entry('a', '0', 'x', '')}))!
t.eq(error.InvalidArchive, archive.list(root + '/huge.tar').unwrap_error())
pax := entry('PaxHeader', 'x', '29 size=18446744073709551615\n', '')
os.write_file_bytes(root + '/huge.tar', tar({pax, entry('d/', '5', '', ''), entry('a', '0', 'x', '')}))!
t.eq(error.InvalidArchive, archive.list(root + '/huge.tar').unwrap_error())
big_size := []byte{0x80, 0, 0, 0, 0x3f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff}
os.write_file_bytes(root + '/huge.tar', tar({entry('a', '0', 'x', ''), with_size(entry('b', '0', '', ''), big_size)}))!
t.eq(error.TooBig, archive.extract(root + '/huge.tar', root + '/huge').unwrap_error())

-- A zip name of 65535 bytes, the most that its field holds.
w2 := archive.writer(root + '/longname.zip')!
w2.add_bytes('z'.repeat(65535), 'x')!
w2.finish()!
t.eq(65535, archive.list(root + '/longname.zip')![0].name.len())

-- An old tar marks a directory by the `/` at the end of a file name. A hard link to itself is skipped.
os.write_file_bytes(root + '/v7.tar', tar({entry('dir/', '0', '', ''), entry('dir/f', '0', 'v7', ''), entry('dir/f', '1', '', 'dir/f')}))!
archive.extract(root + '/v7.tar', root + '/v7')!
t.eq('v7', os.read_file(root + '/v7/dir/f')!)

-- A zip skips a link to nothing.
if meta.system() != .windows:
    os.symlink('missing', src + '/dangling')!
    archive.create(root + '/d.zip', {'src'}, {base: root})!
    os.remove_file(src + '/dangling')!
    for archive.list(root + '/d.zip')! |e|:
        t.eq(false, e.name.contains('dangling'))

-- Limits: the size of the files and the number of entries.
t.eq(error.TooBig, archive.extract(root + '/t.tar', root + '/big', {max_size: 1000}).unwrap_error())
t.eq(error.TooBig, archive.extract(root + '/t.zip', root + '/many', {max_entries: 3}).unwrap_error())

-- Damaged archives.
zip := os.read_file_bytes(root + '/t.zip')!
var broken []byte = zip
broken[zip.len() / 2] = broken[zip.len() / 2] ~ 0xff
os.write_file_bytes(root + '/broken.zip', broken)!
t.eq(error.InvalidArchive, archive.extract(root + '/broken.zip', root + '/broken').unwrap_error())
tgz := os.read_file_bytes(root + '/t.tar.gz')!
os.write_file_bytes(root + '/cut.tar.gz', tgz[0..tgz.len() / 2])!
t.eq(error.InvalidArchive, archive.extract(root + '/cut.tar.gz', root + '/cut').unwrap_error())
os.write_file(root + '/text.tar', 'not an archive'.repeat(100))!
t.eq(error.InvalidArchive, archive.open(root + '/text.tar').unwrap_error())
t.eq(error.NotFound, archive.open(root + '/none.tar').unwrap_error())

os.remove_dir_all(root)!

-- A tar entry: a header block, its content and its padding.
fn entry(name str, flag str, content str, link str) -> []byte:
    return entry_mode(name, flag, content, link, 0o644)

fn entry_mode(name str, flag str, content str, link str, mode int) -> []byte:
    fields := pad(name, 100) + num(mode, 8) + num(0, 8) + num(0, 8) + num(content.len(), 12) + num(0, 12)
    rest := flag + pad(link, 100) + 'ustar\x0000' + '\x00'.repeat(247)
    var sum int = 0
    for (fields + ' '.repeat(8) + rest).to_bytes() |b|:
        sum += int(b)
    head := fields + sum.fmt(.oct, {pad: '0', width: 6}) + '\x00 ' + rest
    return (head + content + '\x00'.repeat((512 - content.len() % 512) % 512)).to_bytes()

-- The header with another size field, such as a base-256 one, and its checksum again.
fn with_size(e []byte, size []byte) -> []byte:
    var b []byte = e
    for 0..12 |i|:
        b[124 + i] = size[i]
    for 0..8 |i|:
        b[148 + i] = ' '
    var sum int = 0
    for 0..512 |i|:
        sum += int(b[i])
    digits := sum.fmt(.oct, {pad: '0', width: 6}).to_bytes()
    for 0..6 |i|:
        b[148 + i] = digits[i]
    b[154] = 0
    return b

fn tar(entries [][]byte) -> []byte:
    var out []byte = {}
    for entries |e|:
        out += e
    for 0..1024:
        out += 0
    return out

fn pad(s str, n int) -> str:
    return s + '\x00'.repeat(n - s.len())

fn num(v int, n int) -> str:
    return v.fmt(.oct, {pad: '0', width: n - 1}) + '\x00'

--cytest: pass
