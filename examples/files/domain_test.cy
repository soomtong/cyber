-- Tests of the domain rules of this directory. The disk is played by small functions, so no file is touched.
use copy_tree './copy_tree.cy'
use dup_finder './dup_finder.cy'
use rename './bulk_rename.cy'
use test

-- Every file has the same hash here, so only the comparison of the contents tells the files apart.
fn same_hash(_p str) -> !int:
    return 1

fn first_letter(a str, b str) -> !bool:
    return a[0] == b[0]

fn file(path str, inode int) -> dup_finder.File:
    return {path: path, size: 10, id: dup_finder.FileId{1, inode}}

files := []dup_finder.File{file('a1', 1), file('b1', 2), file('a2', 3), file('b2', 4), file('c', 5), file('a3', 1)}
found := dup_finder.find_copies(&files, 0, {hash: same_hash, same: first_letter})
test.eq(2, found.copies.len())
-- `a3` is another name of `a1`.
test.eq('a1,a2', found.copies[0].paths.join(','))
test.eq('b1,b2', found.copies[1].paths.join(','))
test.eq(10, found.copies[0].wasted())
test.eq(0, dup_finder.find_copies(&files, 11, {hash: same_hash, same: first_letter}).copies.len())

-- A plan may use the names that its own files leave, but not those of files that stay.
fn there(name str) -> ?rename.Inode:
    return switch name:
        case '2' => rename.Inode{2}
        case '3' => rename.Inode{3}
        case 'stays' => rename.Inode{9}
        else => none

fn is_safe(renames []rename.Rename) -> bool:
    return switch rename.review('d', renames, there):
        case .safe => true
        case .refused => false

test.eq(true, is_safe({{from: '2', to: '1'}, {from: '3', to: '2'}}))
test.eq(false, is_safe({{from: '2', to: 'stays'}}))
test.eq(false, is_safe({{from: '2', to: 'x'}, {from: '3', to: 'x'}}))
test.eq(false, is_safe({{from: '2', to: 'a/b'}}))

-- The numbers count the files that match, with the zeros of the template.
renames := rename.Rule.parse(`p(\d)`, '##-$1')!.plan({'.p1', 'p7', 'q', 'p8'})!
test.eq(2, renames.len())
test.eq('01-7', renames[0].to)
test.eq('02-8', renames[1].to)

-- What a copy needs follows from the two entries.
old := copy_tree.Entry.file({size: 3, mtime: 100})
new := copy_tree.Entry.file({size: 3, mtime: 101})
test.eq(true, copy_tree.decide(old, old) == .keep_file)
test.eq(true, copy_tree.decide(new, none) == copy_tree.Step.add_file(3))
test.eq(true, copy_tree.decide(new, old) == copy_tree.Step.update_file(3))
test.eq(true, copy_tree.decide(new, copy_tree.Entry.directory) == copy_tree.Step.replace_by_file(3))
test.eq(true, copy_tree.decide(.directory, new) == .replace_by_directory)
test.eq(true, copy_tree.decide(.other, old) == .skip)

report := copy_tree.Report{}
for {copy_tree.Step.add_file(3), copy_tree.Step.update_file(4), .keep_file, .remove} |step|:
    report.count(step)
test.eq('1 copied, 1 updated, 1 unchanged, 1 removed (7 B)', report.summary())
