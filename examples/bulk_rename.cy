-- Renames many files at once by a regular expression, like `rename` of Perl. Each file of a directory whose whole name
-- matches the pattern gets the name that the template makes. In the template, `$1` or `${name}` stands for a group of
-- the pattern. `#` stands for the number of the file among the files that match, counted in name order by bytes, with
-- at least as many digits as there are `#` (`###` gives `007`). Files whose names start with `.` are left alone.
-- It shows the plan, and renames only with `-apply`. A plan is refused as a whole when it gives one name to two files,
-- or gives a file the name of a file that stays. A rename that fails halfway puts every file back.
--   cyber examples/bulk_rename.cy photos 'IMG_(\d+)\.JPG' 'holiday-###.jpg'
--   cyber examples/bulk_rename.cy -apply photos '(.+)\.jpeg' '$1.jpg'
--   cyber examples/bulk_rename.cy
-- Without arguments it renames a few files in a temporary directory.
use os
use regex

type Rename:
    from str
    to   str

-- The directory, inside the one being renamed, where the files wait between the two steps of `apply`.
const Waiting = '.bulk-rename'

type RenameError error:
    case Refused

-- The renames for the files of `dir` whose name matches `pattern`, in name order.
fn plan(dir str, pattern str, template str) -> ![]Rename:
    re := regex.compile('^(?:%{pattern})$')!
    hashes := regex.compile(`#+`)!
    var renames []Rename = {}
    n := 0
    for os.read_dir(dir)! |e|:
        if e.kind != .file or e.name.starts_with('.') or !re.is_match(e.name):
            continue
        n += 1
        numbered := hashes.replace_all(template, |c| str(n).pad_left(c[0].len(), '0'))
        to := re.replace(e.name, numbered)
        if to != e.name:
            renames += Rename{from: e.name, to: to}
    return renames

fn is_name(s str) -> bool:
    if s.len() == 0 or s == '.' or s == '..':
        return false
    for {'/', '\\', '\x00', '\n'} |bad|:
        if s.contains(bad):
            return false
    return true

-- Why the plan cannot be done, or `none` when it can. A name that a file has is taken, unless that file is itself one
-- that moves. The name or the inode of the file tells whether it is, so that `a.txt` to `A.txt` passes where the file
-- system takes the two for one name.
-- On Windows the inode is 0 for a file that cannot be opened. The name of such a file counts as taken, unless a file
-- of exactly that name is one that moves.
fn check(dir str, renames &[]Rename) -> ?str:
    moving := Set[int]{}
    froms := Set[str]{}
    for renames |r|:
        froms.add(r.from)
        inode := (os.file_info(dir + '/' + r.from) !else continue).inode
        if inode != 0:
            moving.add(inode)
    taken := Map[str, str]{}
    for renames |r|:
        if !is_name(r.to):
            return '`%{r.from}` would be named `%{r.to}`, which is not a file name.'
        if taken.get(r.to) |other|:
            return '`%{other}` and `%{r.from}` would both be named `%{r.to}`.'
        taken[r.to] = r.from
        if os.file_info(dir + '/' + r.to) !else none |there|:
            if !froms.contains(r.to) and (there.inode == 0 or !moving.contains(there.inode)):
                return '`%{r.from}` would be named `%{r.to}`, which is taken.'
    if os.file_exists(dir + '/' + Waiting):
        return '`%{dir}/%{Waiting}` is there from a run that stopped: put back its files, whose old names that run printed.'
    return none

-- Renames in two steps: every file into `Waiting`, then each to its new name. So a file can take the name that
-- another one leaves (`3` to `2` while `2` goes to `1`). Neither step replaces a file: a name that the check could not
-- see as taken (`A` and `a` on a file system that ignores case) stops the rename, and every file goes back.
fn apply(dir str, renames &[]Rename) -> !void:
    wait := dir + '/' + Waiting
    os.create_dir(wait) !else |err|:
        if err == error.AlreadyExists:
            eprint('`%{wait}` is in the way: rename or remove it first.')
            return error.Refused
        return err
    moved, done := 0, 0
    try:
        for renames |i, r|:
            os.rename_new(dir + '/' + r.from, '%{wait}/%{i}')!
            moved += 1
        for renames |i, r|:
            os.rename_new('%{wait}/%{i}', dir + '/' + r.to)!
            done += 1
    else |err|:
        r := renames[if (moved < renames.len()) moved else done]
        eprint('Could not rename `%{r.from}` to `%{r.to}`: %{err}. Putting the files back.')
        put_back(dir, renames, moved, done)!
        return error.Refused
    os.remove_dir(wait)!

-- Undoes `apply` after `moved` files went into `Waiting` and `done` of them went on to their new names. When that
-- fails too, it prints the old name of each file that is not back yet.
fn put_back(dir str, renames &[]Rename, moved int, done int) -> !void:
    wait := dir + '/' + Waiting
    try:
        for renames[..done] |i, r|:
            os.rename_new(dir + '/' + r.to, '%{wait}/%{i}')!
        for renames[..moved] |i, r|:
            os.rename_new('%{wait}/%{i}', dir + '/' + r.from)!
        os.remove_dir(wait)!
    else |err|:
        eprint('Could not put the files back: %{err}. Their old names:')
        for renames[..done] |r|:
            if os.file_exists(dir + '/' + r.to):
                eprint('  %{dir}/%{r.to} was %{r.from}')
        for renames[..moved] |i, r|:
            if os.file_exists('%{wait}/%{i}'):
                eprint('  %{wait}/%{i} was %{r.from}')
        return err

-- Shows the plan for the files of `dir`, and renames them when `do_apply` is true. For a plan that cannot be done, it
-- prints the reason and returns `error.Refused`.
fn run(dir str, pattern str, template str, do_apply bool) -> !void:
    renames := plan(dir, pattern, template)!
    if renames.len() == 0:
        print('No file to rename.')
        return
    for renames |r|:
        print('%{r.from} -> %{r.to}')
    if check(dir, &renames) |why|:
        eprint(why)
        return error.Refused
    if do_apply:
        apply(dir, &renames)!
        print('Renamed %{renames.len()}.')
    else:
        print('Nothing renamed yet: add -apply.')

fn demo() -> !void:
    dir := os.make_temp_dir('bulk-rename-')!
    for {'IMG_0412.JPG', 'IMG_0007.JPG', 'IMG_0101.JPG', 'notes.txt', 'scan-2.png', 'scan-3.png', 'scan-4.png'} |name|:
        os.write_file(dir + '/' + name, name)!

    print('Number the photos:')
    run(dir, `IMG_(\d+)\.JPG`, 'holiday-###.jpg', true)!
    print('\nClose the gap that a removed scan left, onto names that are being freed:')
    run(dir, `scan-\d+\.png`, 'scan-#.png', true)!
    print('\nA plan that puts two files on one name:')
    run(dir, `holiday-\d+\.jpg`, 'holiday.jpg', true) !else |err|:
        if err != error.Refused:
            return err
        print('Refused: nothing renamed.')
    print('\nNow:')
    for os.read_dir(dir)! |e|:
        print('  %{e.name}')
    os.remove_dir_all(dir)!

fn main() -> !void:
    args := os.parse_args({'apply'})
    rest := args.rest[1..]
    if rest.len() == 0:
        demo()!
        return
    if rest.len() != 3:
        eprint('Usage: cyber bulk_rename.cy [-apply] <directory> <pattern> <template>')
        os.exit(2)
    dir, pattern, template := rest[0], rest[1], rest[2]
    run(dir, pattern, template, args.contains('apply')) !else |err|:
        switch err:
            case error.Refused:
                os.exit(1)
            case error.Syntax:
                eprint('The pattern does not compile: `%{pattern}`.')
            else:
                eprint('Can not rename in `%{dir}`: %{err}')
        os.exit(2)
