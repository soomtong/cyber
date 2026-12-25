-- Builds a graph from a list of links and tells whether it is connected: whether every node can reach every other.
-- A link is a line `a - b` (both ways) or `a -> b` (one way). The links come from a file or a pipe, or are a
-- built-in set without them:
--   cyber examples/connected.cy
--   cyber examples/connected.cy links.txt
--   printf 'a - b\nc - d\n' | cyber examples/connected.cy
-- The graph keeps the links out of each node in a list (an adjacency list). A breadth-first search from a node
-- finds every node it can reach; repeated from each node that no search found yet, it splits the graph into its
-- connected components. Links that go one way can make a graph that is connected when the direction is ignored
-- (weakly) but where some node cannot get back (not strongly). Kosaraju's algorithm finds the strongly connected
-- components with two rounds of searches: depth-first on the graph, then breadth-first on the graph with every link
-- reversed.
use os
use regex

const Sample = '''# A network of servers. `->` is a link that only works one way.
web1 - lb
web2 - lb
lb - api
api - db
api -> cache
cache -> api
api -> queue
queue -> worker
worker -> mail
backup - archive'''

type Graph:
    names []str
    ids   Map[str, int]
    -- The links out of each node, and into it.
    out [][]int
    in  [][]int
    -- Whether every link goes both ways.
    undirected bool

-- The number of a node, added when it is new.
fn (&&Graph) id(name str) -> int:
    if self.ids.get(name) |id|:
        return id
    self.names += name
    self.out += []int{}
    self.in += []int{}
    self.ids[name] = self.names.len() - 1
    return self.names.len() - 1

fn (&&Graph) link(a int, b int):
    self.out[a] += b
    self.in[b] += a

-- Reads the links of `text`. Blank lines and lines from `#` on are left out.
fn parse(text str) -> !Graph:
    -- A number after the link, such as the weight of an edge, is left out.
    link := regex.compile(`^\s*([\w.]+)\s*(->|-)\s*([\w.]+)(?:\s+\d+)?\s*$`)!
    var g Graph = {names: {}, ids: {}, out: {}, in: {}, undirected: true}
    for text.split('\n') |i, line|:
        body := line[..(line.index('#') ?else line.len())]
        if body.trim().len() == 0:
            continue
        c := link.captures(body) ?else:
            eprint('Line %{i + 1}: expected `a - b` or `a -> b`, found `%{line}`.')
            return error.InvalidArgument
        a, b := g.id(c[1]), g.id(c[3])
        g.link(a, b)
        if c[2] == '-':
            g.link(b, a)
        else:
            g.undirected = false
    return g

-- The components when the direction of the links is ignored, by breadth-first search: the nodes of each, in the
-- order the search finds them.
fn (&Graph) components() -> [][]int:
    var comps [][]int = {}
    seen := []bool(self.names.len(), false)
    for 0..self.names.len() |start|:
        if seen[start]:
            continue
        seen[start] = true
        -- The queue is the component itself: the search takes the nodes in the order it adds them.
        var comp []int = {start}
        head := 0
        while head < comp.len():
            node := comp[head]
            head += 1
            for self.out[node] + self.in[node] |next|:
                if !seen[next]:
                    seen[next] = true
                    comp += next
        comps += comp
    return comps

-- The strongly connected components, by Kosaraju's algorithm. The first search lists the nodes in the order it
-- finishes them. The second takes them from the last finished, on the reversed links: each search there stays in
-- one strongly connected component.
fn (&Graph) strong_components() -> [][]int:
    n := self.names.len()
    var order []int = {}
    seen := []bool(n, false)
    for 0..n |start|:
        if !seen[start]:
            finish_order(self.out, start, &&seen, &&order)
    var comps [][]int = {}
    var comp_of []int = []int(n, -1)
    for order.len()..>0 |k|:
        start := order[k - 1]
        if comp_of[start] != -1:
            continue
        var comp []int = {start}
        comp_of[start] = comps.len()
        head := 0
        while head < comp.len():
            for self.in[comp[head]] |prev|:
                if comp_of[prev] == -1:
                    comp_of[prev] = comps.len()
                    comp += prev
            head += 1
        comps += comp
    return comps

-- Adds the nodes that a depth-first search from `start` finishes to `order`, in the order it finishes them. The
-- search keeps its own stack of nodes and of the next link to follow from each, so a long path does not need deep
-- recursion.
fn finish_order(links [][]int, start int, seen &&[]bool, order &&[]int):
    var stack [][2]int = {{start, 0}}
    seen.*[start] = true
    while stack.len() > 0:
        top := stack.len() - 1
        node, k := stack[top][0], stack[top][1]
        if k < links[node].len():
            stack[top][1] = k + 1
            next := links[node][k]
            if !seen.*[next]:
                seen.*[next] = true
                stack += [2]int{next, 0}
        else:
            order.* += stack.pop().?[0]

fn (&Graph) names_of(nodes []int) -> str:
    var names []str = {}
    for nodes |node|:
        names += self.names[node]
    names.sort()
    return names.join(', ')

fn main() -> !void:
    args := os.args()[1..]
    var text str = Sample
    if args.len() > 0:
        text = os.read_file(args[0])!
    else !os.stdin().is_terminal():
        text = os.read_stdin()!
    g := parse(text) !else os.exit(1)
    if g.names.len() == 0:
        print('No links.')
        return
    links := 0
    for g.out |out|:
        links += out.len()
    print('%{g.names.len()} nodes, %{links} links one way.')
    for g.names |node, name|:
        var to []str = {}
        for g.out[node] |next|:
            to += g.names[next]
        print('  %{name} -> %{if (to.len() > 0) to.join(', ') else '(none)'}')

    comps := g.components()
    if comps.len() == 1:
        print(if (g.undirected) 'Connected.' else 'Connected when the direction of the links is ignored.')
    else:
        print('Not connected: %{comps.len()} components.')
        for comps |comp|:
            print('  %{g.names_of(comp)}')
    if g.undirected:
        return
    strong := g.strong_components()
    if strong.len() == 1:
        print('Strongly connected: every node reaches every other along the links.')
    else:
        print('%{strong.len()} strongly connected components (the nodes in one reach each other):')
        for strong |comp|:
            print('  %{g.names_of(comp)}')
