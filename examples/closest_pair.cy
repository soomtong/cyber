-- The closest pair of points: of n points in the plane, find the two that are nearest to each other. Measuring
-- every pair takes n(n-1)/2 distances. Dividing the points at the middle x, solving each half and then looking only
-- at a narrow strip around the dividing line takes O(n log n), since a point of the strip has at most 7 others to
-- measure. Up to 5,000 points, both ways are run and must agree. The points are `x,y` arguments, lines of `x,y` from a
-- pipe, or a count of random points (1,000 when left out) and a seed:
--   cyber examples/closest_pair.cy 0,0 5,1 2,3 4,4 1.5,2
--   cyber examples/closest_pair.cy 100000 7
--   printf '0,0\n3,4\n1,1\n' | cyber examples/closest_pair.cy
--   cyber examples/closest_pair.cy
use math
use os
use random

const MaxPoints = 1_000_000
const RandomCount = 1_000
const RandomSeed = 1
-- Random points lie in the square from 0 to this on each side.
const RandomSide = 1_000.0
-- More points than this are not measured pair by pair: 5,000 points are 12,497,500 pairs.
const MaxBrute = 5_000
-- Coordinates up to this in size, so that the difference of two stays finite.
const MaxCoord = 1e300

type Point:
    with Display
    x float
    y float

fn (&Point) text() -> str:
    return '(%{self.x.fmt({digits: 6})}, %{self.y.fmt({digits: 6})})'

fn dist(a Point, b Point) -> float:
    return math.hypot(a.x - b.x, a.y - b.y)

-- Two points and the distance between them.
type Pair:
    a    Point
    b    Point
    dist float

-- Measures every pair.
fn brute_force(points []Point) -> Pair:
    best := Pair{a: points[0], b: points[1], dist: dist(points[0], points[1])}
    for 0..points.len() |i|:
        for i+1..points.len() |j|:
            d := dist(points[i], points[j])
            if d < best.dist:
                best = {a: points[i], b: points[j], dist: d}
    return best

-- The state of the divide and conquer search. `by_x` is sorted by x. Each call fills its part of `by_y` with the
-- same points sorted by y, by merging the two halves that the calls below it sorted.
type Search:
    by_x     []Point
    by_y     []Point
    tmp      []Point
    best     Pair
    measured int

fn (&&Search) measure(a Point, b Point):
    self.measured += 1
    d := dist(a, b)
    if d < self.best.dist:
        self.best = {a: a, b: b, dist: d}

-- Puts the closest pair of `by_x[lo..hi]` in `best` if it is nearer than the pair there, and fills `by_y[lo..hi]` with
-- the points sorted by y.
fn (&&Search) solve(lo int, hi int):
    if hi - lo <= 3:
        for lo..hi |i|:
            for i+1..hi |j|:
                self.measure(self.by_x[i], self.by_x[j])
            self.by_y[i] = self.by_x[i]
        self.by_y[lo..hi].sort_by_key(|p| p.y)
        return
    mid := (lo + hi) / 2
    mid_x := self.by_x[mid].x
    self.solve(lo, mid)
    self.solve(mid, hi)
    self.merge(lo, mid, hi)

    -- The points within `best.dist` of the dividing line, by y. Each one is measured only against the points that are
    -- less than `best.dist` above it. Those are few: with d for `best.dist`, they fit in a box 2d wide and d high, and
    -- the points of one half are at least d apart.
    strip := 0
    for lo..hi |i|:
        p := self.by_y[i]
        if math.abs(p.x - mid_x) < self.best.dist:
            self.tmp[strip] = p
            strip += 1
    for 0..strip |i|:
        j := i + 1
        while j < strip and self.tmp[j].y - self.tmp[i].y < self.best.dist:
            self.measure(self.tmp[i], self.tmp[j])
            j += 1

-- Merges `by_y[lo..mid]` and `by_y[mid..hi]`, each sorted by y.
fn (&&Search) merge(lo int, mid int, hi int):
    i, j, k := lo, mid, lo
    while k < hi:
        if j == hi or (i < mid and self.by_y[i].y <= self.by_y[j].y):
            self.tmp[k] = self.by_y[i]
            i += 1
        else:
            self.tmp[k] = self.by_y[j]
            j += 1
        k += 1
    for lo..hi |k|:
        self.by_y[k] = self.tmp[k]

-- The search over `by_x`, which is sorted by x. Its `best` is the closest pair.
fn divide_and_conquer(by_x []Point) -> Search:
    n := by_x.len()
    search := Search{
        by_x: by_x,
        by_y: []Point(n, by_x[0]),
        tmp: []Point(n, by_x[0]),
        best: {a: by_x[0], b: by_x[1], dist: math.inf},
        measured: 0,
    }
    search.solve(0, n)
    return search

-- The point in `text`, such as `3,4` or `-1.5, 2e3`, or `none` after saying what is wrong with it.
fn parse_point(text str) -> ?Point:
    parts := text.split(',')
    if parts.len() == 2:
        x := float.parse(parts[0].trim()) !else math.nan
        y := float.parse(parts[1].trim()) !else math.nan
        -- `float.parse` takes `inf` and `nan` too.
        if math.is_finite(x) and math.is_finite(y) and math.abs(x) <= MaxCoord and math.abs(y) <= MaxCoord:
            return Point{x: x, y: y}
    eprint('`%{text.trim()}` is not a point `x,y` of two numbers up to 1e300 in size, such as `3,4` or `-1.5,2e3`.')
    return none

fn parse_int(text str, what str, lo int, hi int) -> ?int:
    n := int.parse(text.trim()) !else:
        eprint('`%{text.trim()}` is not a whole number.')
        return none
    if n < lo or n > hi:
        eprint('Choose %{what} from %{lo.fmt(.dec, {sep: ','})} to %{hi.fmt(.dec, {sep: ','})}.')
        return none
    return n

fn random_points(count int, seed int) -> []Point:
    rng := random.Rng(seed)
    var points []Point = {}
    for 0..count:
        points += Point{x: rng.uniform(0, RandomSide), y: rng.uniform(0, RandomSide)}
    return points

fn main() -> !void:
    args := os.args()[1..]
    var points []Point = {}
    if args.len() > 0 and args[0].contains(','):
        for args |arg|:
            points += parse_point(arg) ?else os.exit(1)
    else args.len() == 0 and !os.stdin().is_terminal():
        for os.stdin_lines() |line|:
            if line.trim().len() > 0:
                points += parse_point(line) ?else os.exit(1)
        else |err|:
            eprint('Can not read the points: %{err}')
            os.exit(1)
    else:
        if args.len() > 2:
            eprint('Give points `x,y`, or a count of random points and a seed, such as `1000 7`.')
            os.exit(1)
        count := if (args.len() > 0) parse_int(args[0], 'a count', 2, MaxPoints) ?else os.exit(1) else RandomCount
        seed := if (args.len() > 1) parse_int(args[1], 'a seed', 0, int.max) ?else os.exit(1) else RandomSeed
        points = random_points(count, seed)
        print('%{count.fmt(.dec, {sep: ','})} random points in the square from 0 to %{RandomSide.fmt({places: 0})}, seed %{seed}.')
    n := points.len()
    if n < 2 or n > MaxPoints:
        eprint('Give from 2 to %{MaxPoints.fmt(.dec, {sep: ','})} points, found %{n}.')
        os.exit(1)

    -- In place: the brute force does not mind the order.
    points.sort_by_key(|p| p.x)
    search := divide_and_conquer(points)
    best := search.best
    print('Closest pair: %{best.a} and %{best.b}, %{best.dist.fmt({digits: 6})} apart.')
    pairs := n * (n - 1) / 2
    print('Divide and conquer measured %{search.measured.fmt(.dec, {sep: ','})} of the %{pairs.fmt(.dec, {sep: ','})} pairs.')
    if n > MaxBrute:
        print('Brute force skipped above %{MaxBrute.fmt(.dec, {sep: ','})} points.')
        return
    check := brute_force(points)
    if check.dist != best.dist:
        eprint('Brute force found %{check.a} and %{check.b}, %{check.dist.fmt({digits: 6})} apart.')
        os.exit(1)
    print('Brute force measured them all and agrees.')
