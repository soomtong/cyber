-- Finds an Eulerian path, which uses every edge of a graph exactly once, or an Eulerian cycle, which also ends
-- where it starts, or tells why there is none. Each line is an edge `a - b` (either way) or `a -> b` (one way), and
-- an edge can repeat. The edges come from a file or a pipe. Without them, two built-in graphs are tried: the seven
-- bridges of Königsberg, where Euler showed in 1736 that no walk crosses each bridge once, and a house drawn
-- without lifting the pen:
--   cyber examples/euler_path.cy
--   cyber examples/euler_path.cy edges.txt
-- A walk that uses each edge once enters and leaves each node it passes through equally often. So a cycle needs an
-- even number of edges at every node (as many in as out for one-way edges), and a path may have two exceptions,
-- where it starts and ends. Hierholzer's algorithm then walks from the start along unused edges until it is stuck,
-- which can only happen at the end; going back, it splices in a loop from each node that still has unused edges.
-- It takes time linear in the number of edges.
use os
use regex

const Konigsberg = '''# The two banks, the island Kneiphof and the island Lomse, and the seven bridges between them.
North - Kneiphof
North - Kneiphof
North - Lomse
South - Kneiphof
South - Kneiphof
South - Lomse
Kneiphof - Lomse'''

const House = '''# The house of Santa Claus: a square with both diagonals and a roof.
BottomLeft - BottomRight
BottomLeft - TopLeft
BottomLeft - TopRight
BottomRight - TopLeft
BottomRight - TopRight
TopLeft - TopRight
TopLeft - Roof
TopRight - Roof'''

type Edge:
    from int
    to   int

type Graph:
    names    []str
    ids      Map[str, int]
    edges    []Edge
    directed bool
    -- The edges at each node, by their number: the edges out of it when they go one way.
    at [][]int

-- The number of a node, added when it is new.
fn (&&Graph) id(name str) -> int:
    if self.ids.get(name) |id|:
        return id
    self.names += name
    self.at += []int{}
    self.ids[name] = self.names.len() - 1
    return self.names.len() - 1

-- Reads the edges of `text`. Blank lines and lines from `#` on are left out. The edges must all go either way or
-- all one way.
fn parse(text str) -> !Graph:
    -- A number after the edge, such as its weight, is left out.
    edge := regex.compile(`^\s*([\w.]+)\s*(->|-)\s*([\w.]+)(?:\s+\d+)?\s*$`)!
    var g Graph = {names: {}, ids: {}, edges: {}, directed: false, at: {}}
    var kinds []str = {}
    for text.split('\n') |i, line|:
        body := line[..(line.index('#') ?else line.len())]
        if body.trim().len() == 0:
            continue
        c := edge.captures(body) ?else:
            eprint('Line %{i + 1}: expected `a - b` or `a -> b`, found `%{line}`.')
            return error.InvalidArgument
        if !kinds.contains(c[2]):
            kinds += c[2]
        e := Edge{from: g.id(c[1]), to: g.id(c[3])}
        g.at[e.from] += g.edges.len()
        if c[2] == '-':
            g.at[e.to] += g.edges.len()
        g.edges += e
    if kinds.len() > 1:
        eprint('The edges mix `-` and `->`. Write them all one way.')
        return error.InvalidArgument
    g.directed = kinds.len() == 1 and kinds[0] == '->'
    return g

-- The other end of edge `e` from `node`.
fn (&Graph) other(e int, node int) -> int:
    edge := self.edges[e]
    return if (edge.from == node) edge.to else edge.from

-- Where an Eulerian walk must start, from the degrees, or why there is none. A cycle can start at any node that has
-- an edge.
type Start:
    node  int
    cycle bool

fn (&Graph) start() -> ?Start:
    n := self.names.len()
    if self.directed:
        out := []int(n, 0)
        in := []int(n, 0)
        for self.edges |e|:
            out[e.from] += 1
            in[e.to] += 1
        var starts []int = {}
        var ends []int = {}
        for 0..n |node|:
            d := out[node] - in[node]
            if d == 1:
                starts += node
            else d == -1:
                ends += node
            else d != 0:
                print('  %{self.names[node]} has %{out[node]} edges out and %{in[node]} in, but a walk leaves a node at most once more than it enters it, or the other way round.')
                return none
        if starts.len() == 0 and ends.len() == 0:
            return Start{node: self.edges[0].from, cycle: true}
        if starts.len() == 1 and ends.len() == 1:
            return Start{node: starts[0], cycle: false}
        print('  %{starts.len()} nodes have one edge out more than in, and %{ends.len()} one in more than out: a path has at most one of each.')
        return none
    var odd []int = {}
    for 0..n |node|:
        if self.at[node].len() % 2 == 1:
            odd += node
    if odd.len() == 0:
        return Start{node: self.edges[0].from, cycle: true}
    if odd.len() == 2:
        return Start{node: odd[0], cycle: false}
    var names []str = {}
    for odd |node|:
        names += '%{self.names[node]} (%{self.at[node].len()})'
    print('  %{odd.len()} nodes have an odd number of edges, and a path allows only two: %{names.join(', ')}.')
    return none

-- The nodes of a walk from `start` that uses each edge once, by Hierholzer's algorithm, or `none` when some edges
-- are out of its reach.
fn (&Graph) walk(start int) -> ?[]int:
    used := []bool(self.edges.len(), false)
    -- The next edge to try at each node: an edge that was used once is never tried again.
    next := []int(self.names.len(), 0)
    var stack []int = {start}
    var walk []int = {}
    while stack.len() > 0:
        node := stack.last()
        edges := &self.at[node]
        while next[node] < edges.len() and used[edges[next[node]]]:
            next[node] += 1
        if next[node] < edges.len():
            e := edges[next[node]]
            used[e] = true
            stack += self.other(e, node)
        else:
            -- Stuck: the node is done, and the walk is read back from here.
            walk += stack.pop().?
    if walk.len() != self.edges.len() + 1:
        return none
    walk.reverse()
    return walk

fn solve(title str, text str) -> !void:
    g := parse(text) !else os.exit(1)
    print('%{title}: %{g.names.len()} nodes, %{g.edges.len()} edges.')
    if g.edges.len() == 0:
        print('  No edges to walk.')
        return
    s := g.start() ?else return
    w := g.walk(s.node) ?else:
        print('  The edges are not all connected, so no walk takes them all.')
        return
    var names []str = {}
    for w |node|:
        names += g.names[node]
    arrow := if (g.directed) ' -> ' else ' - '
    print('  An Eulerian %{if (s.cycle) 'cycle' else 'path'}: %{names.join(arrow)}')

fn main() -> !void:
    args := os.args()[1..]
    if args.len() > 0:
        solve(args[0], os.read_file(args[0])!)!
    else !os.stdin().is_terminal():
        solve('Input', os.read_stdin()!)!
    else:
        solve('Königsberg', Konigsberg)!
        solve('House', House)!
