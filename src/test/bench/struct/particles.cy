use os

-- Moves 1,000 particles 200 times. A particle turns back at the walls. The list holds the structs themselves.
type Particle:
    x  float
    y  float
    vx float
    vy float

fn make_particles() -> []Particle:
    res := []Particle{}
    for 0..1000 |i|:
        n := float(i)
        res += Particle{x: n * 0.1, y: 100.0 - n * 0.1, vx: n * 0.003 - 1.5, vy: 1.5 - n * 0.003}
    return res

fn step(particles &&[]Particle):
    for particles |&&p|:
        p.x += p.vx
        p.y += p.vy
        if p.x < 0 or p.x > 100:
            p.vx = -p.vx
        if p.y < 0 or p.y > 100:
            p.vy = -p.vy

fn run() -> str:
    particles := make_particles()
    for 0..200:
        step(&&particles)
    sum := 0.0
    for particles |&p|:
        sum += p.x * p.y
    return sum.fmt({places: 3})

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
