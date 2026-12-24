'use strict'

const DAYS_PER_YEAR = 365.24
const SOLAR_MASS = 39.47841760435743

// The same work as nbody.cy.
class Body {
    constructor(x, y, z, vx, vy, vz, mass) {
        this.x = x
        this.y = y
        this.z = z
        this.vx = vx
        this.vy = vy
        this.vz = vz
        this.mass = mass
    }
}

function makeBodies() {
    const bodies = [
        new Body(
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            1.0,
        ),
        new Body(
            4.84143144246472090231, -1.16032004402742838778, -0.10362204447112310923,
            0.00166007664274403694, 0.00769901118419740425, -0.0000690460016972063,
            0.00095479193842432661,
        ),
        new Body(
            8.34336671824457987157, 4.1247985641243047894, -0.40352341711432138105,
            -0.00276742510726411817, 0.00499852801234917238, 0.00002304172975737639,
            0.00028588598066613081,
        ),
        new Body(
            12.89436956213913099134, -15.11115140169863124697, -0.22330757889265573368,
            0.00296460137564761618, 0.0023784717395948095, -0.00002965895685402376,
            0.00004366244043351563,
        ),
        new Body(
            15.37969711485091650616, -25.91931460998796410422, 0.17925877295037118131,
            0.00268067772490389322, 0.00162824170038242295, -0.00009515922545197159,
            0.00005151389020466115,
        ),
    ]
    for (const b of bodies) {
        b.vx *= DAYS_PER_YEAR
        b.vy *= DAYS_PER_YEAR
        b.vz *= DAYS_PER_YEAR
        b.mass *= SOLAR_MASS
    }
    return bodies
}

function advance(bodies, dt) {
    const n = bodies.length
    for (let i = 0; i < n; i++) {
        const a = bodies[i]
        for (let j = i + 1; j < n; j++) {
            const b = bodies[j]
            const dx = a.x - b.x
            const dy = a.y - b.y
            const dz = a.z - b.z
            const d2 = dx * dx + dy * dy + dz * dz
            const mag = dt / (d2 * Math.sqrt(d2))
            const mi = a.mass * mag
            const mj = b.mass * mag
            a.vx -= dx * mj
            a.vy -= dy * mj
            a.vz -= dz * mj
            b.vx += dx * mi
            b.vy += dy * mi
            b.vz += dz * mi
        }
    }
    for (const b of bodies) {
        b.x += dt * b.vx
        b.y += dt * b.vy
        b.z += dt * b.vz
    }
}

function energy(bodies) {
    let e = 0
    for (let i = 0; i < bodies.length; i++) {
        const a = bodies[i]
        e += 0.5 * a.mass * (a.vx * a.vx + a.vy * a.vy + a.vz * a.vz)
        for (let j = i + 1; j < bodies.length; j++) {
            const b = bodies[j]
            const dx = a.x - b.x
            const dy = a.y - b.y
            const dz = a.z - b.z
            e -= a.mass * b.mass / Math.sqrt(dx * dx + dy * dy + dz * dz)
        }
    }
    return e
}

function run() {
    const bodies = makeBodies()
    for (let i = 0; i < 10_000; i++) {
        advance(bodies, 0.01)
    }
    return energy(bodies).toFixed(9)
}

const times = []
let result
for (let round = 0; round < 10; round++) {
    const start = performance.now()
    result = run()
    times.push(performance.now() - start)
}

console.log(`time: ${times[0]}`)
console.log(`best: ${Math.min(...times)}`)
console.log(result)
