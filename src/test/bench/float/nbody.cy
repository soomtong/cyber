use math
use os

-- The sun and four planets pull on each other for 10,000 steps. The velocities are per day, and the masses are in
-- units of the sun.
type Body:
    x    float
    y    float
    z    float
    vx   float
    vy   float
    vz   float
    mass float

const DaysPerYear float = 365.24
const SolarMass float = 39.47841760435743

fn make_bodies() -> []Body:
    bodies := []Body{
        Body{
            x: 0.0, y: 0.0, z: 0.0,
            vx: 0.0, vy: 0.0, vz: 0.0,
            mass: 1.0,
        },
        Body{
            x: 4.84143144246472090231, y: -1.16032004402742838778, z: -0.10362204447112310923,
            vx: 0.00166007664274403694, vy: 0.00769901118419740425, vz: -0.0000690460016972063,
            mass: 0.00095479193842432661,
        },
        Body{
            x: 8.34336671824457987157, y: 4.1247985641243047894, z: -0.40352341711432138105,
            vx: -0.00276742510726411817, vy: 0.00499852801234917238, vz: 0.00002304172975737639,
            mass: 0.00028588598066613081,
        },
        Body{
            x: 12.89436956213913099134, y: -15.11115140169863124697, z: -0.22330757889265573368,
            vx: 0.00296460137564761618, vy: 0.0023784717395948095, vz: -0.00002965895685402376,
            mass: 0.00004366244043351563,
        },
        Body{
            x: 15.37969711485091650616, y: -25.91931460998796410422, z: 0.17925877295037118131,
            vx: 0.00268067772490389322, vy: 0.00162824170038242295, vz: -0.00009515922545197159,
            mass: 0.00005151389020466115,
        },
    }
    for bodies |&&b|:
        b.vx *= DaysPerYear
        b.vy *= DaysPerYear
        b.vz *= DaysPerYear
        b.mass *= SolarMass
    return bodies

fn advance(bodies &&[]Body, dt float):
    n := bodies.len()
    for 0..n |i|:
        a := &bodies[i]
        for i + 1..n |j|:
            b := &bodies[j]
            dx := a.x - b.x
            dy := a.y - b.y
            dz := a.z - b.z
            d2 := dx * dx + dy * dy + dz * dz
            mag := dt / (d2 * math.sqrt(d2))
            mi := a.mass * mag
            mj := b.mass * mag
            a.vx -= dx * mj
            a.vy -= dy * mj
            a.vz -= dz * mj
            b.vx += dx * mi
            b.vy += dy * mi
            b.vz += dz * mi
    for bodies |&&b|:
        b.x += dt * b.vx
        b.y += dt * b.vy
        b.z += dt * b.vz

fn energy(bodies &[]Body) -> float:
    e := 0.0
    n := bodies.len()
    for 0..n |i|:
        a := &bodies[i]
        e += 0.5 * a.mass * (a.vx * a.vx + a.vy * a.vy + a.vz * a.vz)
        for i + 1..n |j|:
            b := &bodies[j]
            dx := a.x - b.x
            dy := a.y - b.y
            dz := a.z - b.z
            e -= a.mass * b.mass / math.sqrt(dx * dx + dy * dy + dz * dz)
    return e

fn run() -> str:
    bodies := make_bodies()
    for 0..10000:
        advance(&&bodies, 0.01)
    return energy(&bodies).fmt({places: 9})

var first float = 0
var best float = 0
result := ''
for 0..10 |round|:
    start := os.now()!
    result = run()
    ms := float(os.now()! - start) / 1000000
    if round == 0:
        first = ms
        best = ms
    if ms < best:
        best = ms

print('time: %{first}')
print('best: %{best}')
print(result)
