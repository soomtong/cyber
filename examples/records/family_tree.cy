-- Builds a family tree and names how two people are related: `grandmother`, `great-aunt`, `first cousin once removed`.
-- The domain version of `examples/family_tree.cy`: a `Kinship` is worked out from generations alone, and the English
-- word for it is chosen later, so another language needs only other words.
-- Each line of the tree is a person, `m` or `f`, and the parents after `:`. The tree comes from a file or a pipe, or
-- is a built-in family without them. The arguments are pairs of names:
--   cyber examples/records/family_tree.cy Ivy Rose Rose Ivy Sam Leo
--   cyber examples/records/family_tree.cy -tree=family.txt Ann Ben
use math
use os

-- Domain

type Name(str)

type Sex enum:
    case m
    case f

type Person:
    name Name
    sex Sex
    parents []Name

-- People by name. A person comes after their parents, so nobody is their own ancestor. Private: only `add` puts a person
-- in.
type Tree(-people Map[Name, Person])

-- Why a person cannot be in the tree.
type Refusal enum:
    case twice Name
    case unknown_parent Name
    -- More than two parents, or one parent named twice.
    case bad_parents Name

fn Tree::empty() -> Tree:
    return Tree{Map[Name, Person]{}}

fn (&Tree) has(name Name) -> bool:
    return self.people.contains(name)

-- Adds a person, or tells why not.
fn (&&Tree) add(p Person) -> ?Refusal:
    if self.has(p.name):
        return Refusal.twice(p.name)
    for p.parents |i, parent|:
        if !self.has(parent):
            return Refusal.unknown_parent(parent)
        if i == 2 or p.parents[..i].contains(parent):
            return Refusal.bad_parents(p.name)
    self.people[p.name] = p
    return none

-- What a person is to another by blood. The numbers count generations: a mother is an ancestor of 1, a great-aunt an
-- aunt of 2.
type Kinship enum:
    case same
    case ancestor int
    case descendant int
    case sibling
    case aunt_or_uncle int
    case niece_or_nephew int
    case cousin Cousin

-- `first cousin once removed` has the degree 1 and is removed by 1.
type Cousin(degree int, removed int)

-- What a person is to another when their nearest common ancestor is `up` generations above the first and `down` above
-- the second.
fn Kinship::of(up int, down int) -> Kinship:
    if up == 0 and down == 0: return .same
    if up == 0: return .ancestor(down)
    if down == 0: return .descendant(up)
    if up == 1 and down == 1: return .sibling
    if up == 1: return .aunt_or_uncle(down - 1)
    if down == 1: return .niece_or_nephew(up - 1)
    return .cousin({min(up, down) - 1, math.abs(up - down)})

type Relation:
    kinship Kinship
    -- The nearest common ancestors by name: a couple when both are shared.
    through []Name

type Answer enum:
    case related Relation
    case unrelated
    -- A name that is not in the tree.
    case stranger Name

-- What `a` is to `b`.
fn (&Tree) relate(a Name, b Name) -> Answer:
    for {a, b} |name|:
        if !self.has(name):
            return .stranger(name)
    from_a := self.ancestors(a)
    from_b := self.ancestors(b)
    nearest := []Name{}
    best := 0
    for from_a |e|:
        down := from_b.get(e.key) ?else continue
        sum := e.value + down
        if nearest.len() == 0 or sum < best:
            nearest, best = {e.key}, sum
        else sum == best:
            nearest += e.key
    if nearest.len() == 0:
        return .unrelated
    nearest.sort(|x, y| x.0 < y.0)
    return .related({kinship: Kinship.of(from_a[nearest[0]], from_b[nearest[0]]), through: nearest})

-- Each ancestor of `name`, with the number of generations up, `name` itself at 0. The nearest count wins.
fn (&Tree) ancestors(name Name) -> Map[Name, int]:
    res := Map[Name, int]{}
    res[name] = 0
    queue := []Name{name}
    i := 0
    while i < queue.len():
        cur := queue[i]
        i += 1
        for self.people[cur].parents |p|:
            if !res.contains(p):
                res[p] = res[cur] + 1
                queue += p
    return res

-- Reading

-- `name m` or `name f: parent, parent`, or none for a line that is not a person.
fn Person::parse(line str) -> ?Person:
    parts := line.split(':')
    words := parts[0].split()
    if words.len() != 2 or parts.len() > 2:
        return none
    sex := Sex.from_name(words[1]) ?else return none
    parents := []Name{}
    if parts.len() == 2:
        for parts[1].split(',') |p|:
            if p.trim() != '':
                parents += Name{p.trim()}
    return Person{name: Name{words[0]}, sex: sex, parents: parents}

type TreeRead enum:
    case tree Tree
    case mistake Mistake

-- The line, from 1, that is wrong.
type Mistake(line int, why Why)

type Why enum:
    case not_a_person str
    case refused Refusal

fn Tree::parse(text str) -> TreeRead:
    tree := Tree.empty()
    for text.lines() |i, raw|:
        line := raw.trim()
        if line == '' or line.starts_with('#'):
            continue
        person := Person.parse(line) ?else return .mistake({i + 1, .not_a_person(line)})
        if tree.add(person) |refusal|:
            return .mistake({i + 1, .refused(refusal)})
    return .tree(tree)

-- Words

fn (&Mistake) text() -> str:
    why := switch self.why:
        case .not_a_person |line| => 'expected `name m` or `name f: parent, parent`, found `%{line}`.'
        case .refused |r| => r.text()
    return 'Line %{self.line}: %{why}'

fn (&Refusal) text() -> str:
    return switch self.*:
        case .twice |name| => '`%{name.0}` is in the tree twice.'
        case .unknown_parent |name| => 'the parent `%{name.0}` comes before the child.'
        case .bad_parents |name| => '`%{name.0}` can have two parents, each once.'

fn great(n int, word str) -> str:
    return 'great-'.repeat(n) + word

-- A parent or a child `n` generations away: `father`, `grandfather`, `great-grandfather`.
fn lineal(n int, word str) -> str:
    return if (n == 1) word else great(n - 2, 'grand' + word)

fn ordinal(n int) -> str:
    const Words = [_]str{'first', 'second', 'third', 'fourth', 'fifth'}
    return if (n <= Words.len()) Words[n - 1] else '%{n}th'

fn times(n int) -> str:
    return switch n:
        case 1 => 'once'
        case 2 => 'twice'
        else => '%{n} times'

fn (Cousin) text() -> str:
    cousin := '%{ordinal(self.degree)} cousin'
    return if (self.removed == 0) cousin else '%{cousin} %{times(self.removed)} removed'

-- The word for a man or for a woman.
fn (Sex) pick(male str, female str) -> str:
    return if (self == .m) male else female

fn (&Kinship) word(sex Sex) -> str:
    return switch self.*:
        case .same => 'same person'
        case .ancestor |n| => lineal(n, sex.pick('father', 'mother'))
        case .descendant |n| => lineal(n, sex.pick('son', 'daughter'))
        case .sibling => sex.pick('brother', 'sister')
        case .aunt_or_uncle |n| => great(n - 1, sex.pick('uncle', 'aunt'))
        case .niece_or_nephew |n| => great(n - 1, sex.pick('nephew', 'niece'))
        case .cousin |c| => c.text()

-- The common ancestors, where they are neither of the two people.
fn (&Relation) via() -> str:
    switch self.kinship:
        case .same, .ancestor, .descendant: return ''
        else:
            names := []str{}
            for self.through |name|:
                names += name.0
            return ' (through %{names.join(' and ')})'

fn (&Tree) describe(a Name, b Name) -> str:
    switch self.relate(a, b):
        case .stranger |name|: return '`%{name.0}` is not in the tree.'
        case .unrelated: return '%{a.0} and %{b.0} are not related by blood.'
        case .related |r|:
            if a == b:
                return '%{a.0} is %{a.0}.'
            return '%{a.0} is the %{r.kinship.word(self.people[a].sex)} of %{b.0}%{r.via()}.'

-- Program

const Sample = '''# A family of four generations.
George m
Mary f
Arthur m: George, Mary
Edith f: George, Mary
Helen f
Tom m: Arthur, Helen
Rose f: Arthur, Helen
Frank m
Leo m: Edith, Frank
Sam m: Tom
Ivy f: Rose
Max m: Leo
'''

fn main():
    text := Sample
    names := []str{}
    for os.args()[1..] |arg|:
        if arg.starts_with('-tree='):
            text = os.read_file(arg[6..]) !else |err|:
                eprint('%{arg[6..]}: %{err}')
                os.exit(1)
        else:
            names += arg
    switch Tree.parse(text):
        case .mistake |m|:
            eprint(m.text())
            os.exit(1)
        case .tree |&tree|:
            if names.len() == 0:
                names = {'Ivy', 'Rose', 'Sam', 'Ivy', 'Max', 'Sam', 'George', 'Max', 'Rose', 'Leo', 'Helen', 'Frank'}
            if names.len() % 2 != 0:
                eprint('The names come in pairs.')
                os.exit(1)
            for (0..names.len()).step_by(2) |i|:
                print(tree.describe(Name{names[i]}, Name{names[i + 1]}))
