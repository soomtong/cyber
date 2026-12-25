-- Finds the shortest route between two places of a map with Dijkstra's algorithm. The map is a list of roads, one a
-- line: `Ashby - Brook 7` is a road both ways, `Ashby -> Brook 7` one way only, and the number is its length. The
-- map comes from a file, or is a built-in one without it. Then each line of the input is a query: two places give
-- the shortest route between them, one place the distance to every other place:
--   cyber examples/shortest_path.cy
--   echo 'Ashby Fenwick' | cyber examples/shortest_path.cy roads.txt
-- Dijkstra's algorithm settles the places in the order of their distance from the start. A priority queue
-- (`Heap`) gives the nearest place that is not settled yet, and each road out of it may shorten the way to the
-- place at its other end. With E roads and V places that takes O(E log V) time. A length must not be negative.
use os
use regex

const Sample = '''Ashby - Brook 7
Ashby - Corley 9
Ashby - Fenwick 14
Brook - Corley 10
Brook - Dunmore 15
Corley - Dunmore 11
Corley - Fenwick 2
Dunmore - Elton 6
Elton - Fenwick 9
Elton -> Gale 4
Gale -> Dunmore 3
Harrow - Ivel 5'''

-- The places of a map are listed only when there are at most this many.
const MaxListed = 20

-- The distance to a place that no route reaches.
const Unreachable = int.max

type Road:
    to     int
    length int

type Graph:
    names []str
    ids   Map[str, int]
    -- The roads out of each place.
    roads [][]Road

-- The number of a place, added when it is new.
fn (&&Graph) id(name str) -> int:
    if self.ids.get(name) |id|:
        return id
    self.names += name
    self.roads += []Road{}
    self.ids[name] = self.names.len() - 1
    return self.names.len() - 1

-- Reads the roads of `text`. Blank lines and lines from `#` on are left out.
fn parse(text str) -> !Graph:
    road := regex.compile(`^\s*([\w.]+)\s*(->|-)\s*([\w.]+)\s+(\d+)\s*$`)!
    var g Graph = {names: {}, ids: {}, roads: {}}
    for text.split('\n') |i, line|:
        body := line[..(line.index('#') ?else line.len())]
        if body.trim().len() == 0:
            continue
        c := road.captures(body) ?else:
            eprint('Line %{i + 1}: expected `a - b length` or `a -> b length`, found `%{line}`.')
            return error.InvalidArgument
        a, b := g.id(c[1]), g.id(c[3])
        length := int.parse(c[4])!
        g.roads[a] += Road{to: b, length: length}
        if c[2] == '-':
            g.roads[b] += Road{to: a, length: length}
    return g

-- A place to settle and its distance from the start, in the queue. The least distance comes out first.
type Step:
    dist  int
    place int

fn (&Step) `<`(o &Step) -> bool:
    return self.dist < o.dist

-- The shortest distance from the start to each place, and the place before it on the way.
type Paths:
    dist []int
    -- `-1` at the start and at a place that no route reaches.
    prev []int

fn (&Graph) paths_from(start int) -> Paths:
    n := self.names.len()
    var p Paths = {dist: []int(n, Unreachable), prev: []int(n, -1)}
    p.dist[start] = 0
    queue := Heap[Step]{{dist: 0, place: start}}
    while queue.pop() |s|:
        -- A place can be in the queue more than once. Only the first time, at its least distance, counts.
        if s.dist > p.dist[s.place]:
            continue
        for self.roads[s.place] |r|:
            d := s.dist + r.length
            if d < p.dist[r.to]:
                p.dist[r.to] = d
                p.prev[r.to] = s.place
                queue.push({dist: d, place: r.to})
    return p

-- The way to `to` from the start, such as `Ashby -> Corley -> Fenwick`.
fn (&Graph) way(p &Paths, to int) -> str:
    var places []str = {}
    at := to
    while at != -1:
        places += self.names[at]
        at = p.prev[at]
    places.reverse()
    return places.join(' -> ')

fn (&Graph) show_route(from int, to int):
    p := self.paths_from(from)
    if p.dist[to] == Unreachable:
        print('No route from %{self.names[from]} to %{self.names[to]}.')
    else:
        print('%{p.dist[to]}: %{self.way(&p, to)}')

fn (&Graph) show_all(from int):
    p := self.paths_from(from)
    for p.dist |place, d|:
        if place == from:
            continue
        if d == Unreachable:
            print('  %{self.names[place]}: no route')
        else:
            print('  %{self.names[place]} %{d}: %{self.way(&p, place)}')

fn main() -> !void:
    args := os.args()[1..]
    text := if (args.len() > 0) os.read_file(args[0])! else Sample
    g := parse(text) !else os.exit(1)
    if g.names.len() <= MaxListed:
        print('%{g.names.len()} places: %{g.names.join(', ')}.')
    else:
        print('%{g.names.len()} places.')
    while os.input('from to> ')! |line|:
        var ids []int = {}
        for line.split(' ') |name|:
            if name.len() == 0:
                continue
            id := g.ids.get(name) ?else:
                print('No place `%{name}`.')
                ids = {}
                break
            ids += id
        if ids.len() == 1:
            g.show_all(ids[0])
        else ids.len() == 2:
            g.show_route(ids[0], ids[1])
        else ids.len() > 2:
            print('Give one place or two.')
