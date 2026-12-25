-- Finds a minimum spanning tree: the cheapest set of edges that joins every node of a weighted graph, such as the
-- cables that connect a set of buildings for the least total length. Each line is an edge `a - b weight`. They come
-- from a file or a pipe, or are a built-in set without them:
--   cyber examples/spanning_tree.cy
--   cyber examples/spanning_tree.cy edges.txt
-- Kruskal's algorithm takes the edges from the lightest and keeps each one that joins two nodes not joined yet.
-- A union-find structure answers whether two nodes are joined: each node points toward the root of its group,
-- and joining two groups points one root at the other. Prim's algorithm grows one tree from a node instead, and
-- each time adds the lightest edge from the tree to a node outside it, kept in a priority queue (`Heap`). The two
-- trees can differ where edges weigh the same, but their weight is the same. When the graph is not connected,
-- each part gets its own tree: a spanning forest.
use os
use regex

const Sample = '''# Cable between the buildings of a campus, in meters.
Library - Hall 120
Library - Lab 200
Library - Gym 300
Hall - Lab 90
Hall - Cafe 150
Lab - Cafe 110
Lab - Dorm 240
Cafe - Dorm 180
Cafe - Gym 210
Dorm - Gym 160
Barn - Shed 40'''

type Edge:
    a      int
    b      int
    weight int

type Graph:
    names []str
    ids   Map[str, int]
    edges []Edge

-- The number of a node, added when it is new.
fn (&&Graph) id(name str) -> int:
    if self.ids.get(name) |id|:
        return id
    self.names += name
    self.ids[name] = self.names.len() - 1
    return self.names.len() - 1

-- Reads the edges of `text`. Blank lines and lines from `#` on are left out.
fn parse(text str) -> !Graph:
    edge := regex.compile(`^\s*([\w.]+)\s*-\s*([\w.]+)\s+(\d+)\s*$`)!
    var g Graph = {names: {}, ids: {}, edges: {}}
    for text.split('\n') |i, line|:
        body := line[..(line.index('#') ?else line.len())]
        if body.trim().len() == 0:
            continue
        c := edge.captures(body) ?else:
            eprint('Line %{i + 1}: expected `a - b weight`, found `%{line}`.')
            return error.InvalidArgument
        g.edges += Edge{a: g.id(c[1]), b: g.id(c[2]), weight: int.parse(c[3])!}
    return g

-- Disjoint groups of the numbers `0..n`, each named by its root.
type UnionFind:
    parent []int
    size   []int

fn UnionFind::new(n int) -> UnionFind:
    var uf UnionFind = {parent: []int(n, 0), size: []int(n, 1)}
    for 0..n |i|:
        uf.parent[i] = i
    return uf

-- The root of the group of `x`. On the way up, each node is pointed at its grandparent, which keeps the paths short.
fn (&&UnionFind) find(x int) -> int:
    at := x
    while self.parent[at] != at:
        self.parent[at] = self.parent[self.parent[at]]
        at = self.parent[at]
    return at

-- Joins the groups of `a` and `b`, and returns whether they were apart. The smaller group goes under the larger.
fn (&&UnionFind) join(a int, b int) -> bool:
    ra, rb := self.find(a), self.find(b)
    if ra == rb:
        return false
    if self.size[ra] < self.size[rb]:
        ra, rb = rb, ra
    self.parent[rb] = ra
    self.size[ra] += self.size[rb]
    return true

fn (&Graph) kruskal() -> []Edge:
    -- A copy of a slice shares its elements: sort a clone, so that the graph keeps its order.
    edges := self.edges.clone()
    edges.sort_by_key(|e| e.weight)
    uf := UnionFind.new(self.names.len())
    var tree []Edge = {}
    for edges |e|:
        if uf.join(e.a, e.b):
            tree += e
    return tree

-- An edge in Prim's queue: the lightest comes out first.
type Candidate:
    weight int
    edge   Edge

fn (&Candidate) `<`(o &Candidate) -> bool:
    return self.weight < o.weight

fn (&Graph) prim() -> []Edge:
    n := self.names.len()
    var edges_of [][]Edge = [][]Edge(n, {})
    for self.edges |e|:
        edges_of[e.a] += e
        edges_of[e.b] += Edge{a: e.b, b: e.a, weight: e.weight}
    in_tree := []bool(n, false)
    var tree []Edge = {}
    -- Each node that no tree has reached yet starts a new one.
    for 0..n |start|:
        if in_tree[start]:
            continue
        in_tree[start] = true
        queue := Heap[Candidate]{}
        for edges_of[start] |e|:
            queue.push({weight: e.weight, edge: e})
        while queue.pop() |c|:
            if in_tree[c.edge.b]:
                continue
            in_tree[c.edge.b] = true
            tree += c.edge
            for edges_of[c.edge.b] |e|:
                if !in_tree[e.b]:
                    queue.push({weight: e.weight, edge: e})
    return tree

fn total(tree []Edge) -> int:
    sum := 0
    for tree |e|:
        sum += e.weight
    return sum

fn main() -> !void:
    args := os.args()[1..]
    var text str = Sample
    if args.len() > 0:
        text = os.read_file(args[0])!
    else !os.stdin().is_terminal():
        text = os.read_stdin()!
    g := parse(text) !else os.exit(1)
    if g.edges.len() == 0:
        print('No edges.')
        return
    all := total(g.edges)
    print('%{g.names.len()} nodes, %{g.edges.len()} edges, weighing %{all} in all.')

    tree := g.kruskal()
    parts := g.names.len() - tree.len()
    if parts == 1:
        print('Minimum spanning tree, %{tree.len()} edges:')
    else:
        print('Not connected: a minimum spanning forest of %{parts} trees, %{tree.len()} edges:')
    for tree |e|:
        print('  %{g.names[e.a]} - %{g.names[e.b]} %{e.weight}')
    print('Weight %{total(tree)}, %{all - total(tree)} less than all the edges.')

    by_prim := total(g.prim())
    if by_prim != total(tree):
        panic('Prim gives weight %{by_prim}, Kruskal %{total(tree)}.')
    print('Prim\'s algorithm gives the same weight.')
