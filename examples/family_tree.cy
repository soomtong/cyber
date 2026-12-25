-- Builds a family tree and names how two people are related: `grandmother`, `great-aunt`, `first cousin once removed`.
-- Each line of the tree is a person, `m` or `f`, and the parents after `:`. The tree comes from a file or a pipe, or
-- is a built-in family without them. The arguments are pairs of names:
--   cyber examples/family_tree.cy Ivy Rose Rose Ivy Sam Leo
--   cyber examples/family_tree.cy -tree=family.txt Ann Ben
-- People point at each other by name in a `Map`, not by `^Person`: a parent and a child that held references to
-- each other would keep each other alive. The relation comes from the nearest common ancestor: `up` generations
-- from the first person and `down` from the second.
use math
use os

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

type Sex enum:
    case m
    case f

type Person:
    sex      Sex
    parents  []str
    children []str

type Tree:
    people Map[str, Person]

fn Tree::parse(text str) -> ?Tree:
    t := Tree{people: Map[str, Person]{}}
    for text.lines() |i, raw|:
        line := raw.trim()
        if line.len() == 0 or line.starts_with('#'):
            continue
        parts := line.split(':')
        words := parts[0].split()
        sex := (if (words.len() == 2 and parts.len() <= 2) Sex.from_name(words[1]) else none) ?else:
            eprint('Line %{i + 1}: expected `name m` or `name f: parent, parent`, found `%{line}`.')
            return none
        name := words[0]
        if t.people.contains(name):
            eprint('Line %{i + 1}: `%{name}` is in the tree twice.')
            return none
        parents := []str{}
        tail := if (parts.len() == 2) parts[1] else ''
        for tail.split(',') |p|:
            parent := p.trim()
            if parent.len() == 0:
                continue
            if !t.people.contains(parent):
                eprint('Line %{i + 1}: the parent `%{parent}` comes before the child.')
                return none
            if parents.contains(parent) or parents.len() == 2:
                eprint('Line %{i + 1}: `%{name}` can have two parents, each once.')
                return none
            t.people[parent].children += name
            parents += parent
        t.people[name] = Person{sex: sex, parents: parents, children: {}}
    return t

-- Each ancestor of `name`, with the number of generations up, `name` itself at 0. The nearest count wins.
fn (&Tree) ancestors(name str) -> Map[str, int]:
    res := Map[str, int]{}
    res[name] = 0
    queue := []str{name}
    i := 0
    while i < queue.len():
        cur := queue[i]
        i += 1
        for self.people[cur].parents |p|:
            if !res.contains(p):
                res[p] = res[cur] + 1
                queue += p
    return res

fn great(n int, word str) -> str:
    return 'great-'.repeat(n) + word

fn ordinal(n int) -> str:
    const Words = [_]str{'first', 'second', 'third', 'fourth', 'fifth'}
    return if (n <= Words.len()) Words[n - 1] else '%{n}th'

fn times(n int) -> str:
    return switch n:
        case 1 => 'once'
        case 2 => 'twice'
        else => '%{n} times'

-- The word for a man or for a woman.
fn (Sex) pick(male str, female str) -> str:
    return if (self == .m) male else female

-- A parent or a child `n` generations away: `father`, `grandfather`, `great-grandfather`.
fn lineal(n int, word str) -> str:
    return if (n == 1) word else great(n - 2, 'grand' + word)

-- What `a` is to `b`, where `sex` is that of `a`. Their common ancestor is `up` generations above `a` and `down`
-- generations above `b`.
fn relation(sex Sex, up int, down int) -> str:
    if up == 0:
        return lineal(down, sex.pick('father', 'mother'))
    if down == 0:
        return lineal(up, sex.pick('son', 'daughter'))
    if up == 1 and down == 1:
        return sex.pick('brother', 'sister')
    if up == 1:
        return great(down - 2, sex.pick('uncle', 'aunt'))
    if down == 1:
        return great(up - 2, sex.pick('nephew', 'niece'))
    cousin := '%{ordinal(min(up, down) - 1)} cousin'
    return if (up == down) cousin else '%{cousin} %{times(math.abs(up - down))} removed'

fn (&Tree) describe(a str, b str) -> str:
    for {a, b} |n|:
        if !self.people.contains(n):
            return '`%{n}` is not in the tree.'
    if a == b:
        return '%{a} is %{a}.'
    from_a := self.ancestors(a)
    from_b := self.ancestors(b)
    -- The nearest common ancestors: a couple when `a` and `b` share both.
    var nearest []str = {}
    best := 0
    for from_a |e|:
        down := from_b.get(e.key) ?else continue
        sum := e.value + down
        if nearest.len() == 0 or sum < best:
            nearest, best = {e.key}, sum
        else sum == best:
            nearest += e.key
    if nearest.len() == 0:
        return '%{a} and %{b} are not related by blood.'
    nearest.sort()
    up, down := from_a[nearest[0]], from_b[nearest[0]]
    via := if (up > 0 and down > 0) ' (through %{nearest.join(' and ')})' else ''
    return '%{a} is the %{relation(self.people[a].sex, up, down)} of %{b}%{via}.'

fn main() -> !void:
    var text str = Sample
    names := []str{}
    for os.args()[1..] |arg|:
        if arg.starts_with('-tree='):
            text = os.read_file(arg[6..]) !else |err|:
                eprint('%{arg[6..]}: %{err}')
                os.exit(1)
        else:
            names += arg
    tree := Tree.parse(text) ?else os.exit(1)
    if names.len() == 0:
        names = {'Ivy', 'Rose', 'Sam', 'Ivy', 'Max', 'Sam', 'George', 'Max', 'Rose', 'Leo', 'Helen', 'Frank'}
    if names.len() % 2 != 0:
        eprint('The names come in pairs.')
        os.exit(1)
    for (0..names.len()).step_by(2) |i|:
        print(tree.describe(names[i], names[i + 1]))
