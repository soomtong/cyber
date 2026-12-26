-- Renames many files at once by a regular expression, like `rename` of Perl. The domain version of
-- `examples/bulk_rename.cy`: a plan is worked out from the names alone, `review` turns it into a `SafePlan` or a
-- refusal, and `apply` takes nothing but a `SafePlan`, so a plan that was not reviewed cannot reach the disk.
-- Each file of a directory whose whole name matches the pattern gets the name that the template makes. In the
-- template, `$1` or `${name}` stands for a group of the pattern. `#` stands for the number of the file among the files
-- that match, counted in name order by bytes, with at least as many digits as there are `#` (`###` gives `007`). Files
-- whose names start with `.` are left alone. It shows the plan, and renames only with `-apply`:
--   cyber examples/files/bulk_rename.cy photos 'IMG_(\d+)\.JPG' 'holiday-###.jpg'
--   cyber examples/files/bulk_rename.cy -apply photos '(.+)\.jpeg' '$1.jpg'
--   cyber examples/files/bulk_rename.cy
-- Without arguments it renames a few files in a temporary directory.
use os
use regex

-- Domain

type Rename:
    from str
    to str

-- What names become: those that `pattern` matches as a whole, made over by `template`.
type Rule:
    pattern regex.Regex
    template str

fn Rule::parse(pattern str, template str) -> !Rule:
    return Rule{pattern: regex.compile('^(?:%{pattern})$')!, template: template}

-- The renames for `names`, in their order. A name that stays as it is still counts for the numbers.
fn (&Rule) plan(names []str) -> ![]Rename:
    hashes := regex.compile(`#+`)!
    renames := []Rename{}
    n := 0
    for names |name|:
        if name.starts_with('.') or !self.pattern.is_match(name):
            continue
        n += 1
        numbered := hashes.replace_all(self.template, |c| str(n).pad_left(c[0].len(), '0'))
        to := self.pattern.replace(name, numbered)
        if to != name:
            renames += Rename{from: name, to: to}
    return renames

-- Why a plan cannot be done.
type Refusal enum:
    case bad_name Rename
    case same_name Clash
    case taken Rename
    -- A run that stopped halfway left its files in the waiting directory.
    case unfinished

-- Two files that would get the name `to`.
type Clash(first str, second str, to str)

-- What a name in the directory holds. The inode is 0 where the system does not tell it (Windows, for a file that cannot
-- be opened).
type Inode(int)

type Verdict enum:
    case safe SafePlan
    case refused Refusal

-- Renames in a directory that neither lose a file nor clash there. Private: only `review` makes one.
type SafePlan(-dir str, -renames []Rename)

-- The directory, inside the one being renamed, where the files wait on the way to their new names. While it is there,
-- an earlier run is unfinished.
const Waiting = '.bulk-rename'

fn is_name(s str) -> bool:
    if s.len() == 0 or s == '.' or s == '..':
        return false
    for {'/', '\\', '\x00', '\n'} |bad|:
        if s.contains(bad):
            return false
    return true

-- Reviews a plan against the directory `dir`, whose names `look` tells about. A name that a file has is taken, unless that
-- file is itself one that moves. Its name or its inode tells whether it is, so that `a.txt` to `A.txt` passes where the
-- file system takes the two for one name.
fn review(dir str, renames []Rename, look Func[fn(str) -> ?Inode]) -> Verdict:
    moving := Set[Inode]{}
    froms := Set[str]{}
    for renames |r|:
        froms.add(r.from)
        inode := look(r.from) ?else continue
        if inode != Inode{0}:
            moving.add(inode)
    claimed := Map[str, str]{}
    for renames |r|:
        if !is_name(r.to):
            return Verdict.refused(.bad_name(r))
        if claimed.get(r.to) |other|:
            return Verdict.refused(.same_name({other, r.from, r.to}))
        claimed[r.to] = r.from
        there := look(r.to) ?else continue
        if !froms.contains(r.to) and !moving.contains(there):
            return Verdict.refused(.taken(r))
    if look(Waiting) != none:
        return Verdict.refused(.unfinished)
    return Verdict.safe(SafePlan{dir, renames})

-- Words

fn explain(r Refusal, dir str) -> str:
    return switch r:
        case .bad_name |r| => '`%{r.from}` would be named `%{r.to}`, which is not a file name.'
        case .same_name |c| => '`%{c.first}` and `%{c.second}` would both be named `%{c.to}`.'
        case .taken |r| => '`%{r.from}` would be named `%{r.to}`, which is taken.'
        case .unfinished => '`%{dir}/%{Waiting}` is there from a run that stopped: put back its files, whose old names that run printed.'

-- Disk

fn file_names(dir str) -> ![]str:
    names := []str{}
    for os.read_dir(dir)! |e|:
        if e.kind == .file:
            names += e.name
    return names

fn inode_of(p str) -> ?Inode:
    info := os.file_info(p) !else return none
    return Inode{info.inode}

type ApplyError error:
    case Refused

-- Renames in two steps: every file into `Waiting`, then each to its new name. So a file can take the name that
-- another one leaves (`3` to `2` while `2` goes to `1`). Neither step replaces a file: a name that the review could not
-- see as taken (`A` and `a` on a file system that ignores case) stops the rename, and every file goes back.
fn apply(plan SafePlan) -> !void:
    dir, renames := plan.dir, plan.renames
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
fn put_back(dir str, renames []Rename, moved int, done int) -> !void:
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

-- Program

-- Shows the plan for the files of `dir`, and renames them when `do_apply` is true. A plan that cannot be done ends in
-- `error.Refused` after the reason.
fn run(dir str, pattern str, template str, do_apply bool) -> !void:
    rule := Rule.parse(pattern, template)!
    renames := rule.plan(file_names(dir)!)!
    if renames.len() == 0:
        print('No file to rename.')
        return
    for renames |r|:
        print('%{r.from} -> %{r.to}')
    switch review(dir, renames, |name| inode_of(dir + '/' + name)):
        case .refused |why|:
            eprint(explain(why, dir))
            return error.Refused
        case .safe |plan|:
            if !do_apply:
                print('Nothing renamed yet: add -apply.')
                return
            apply(plan)!
            print('Renamed %{renames.len()}.')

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
