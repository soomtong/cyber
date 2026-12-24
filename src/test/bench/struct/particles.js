'use strict'

// The same work as particles.cy.
class Particle {
    constructor(x, y, vx, vy) {
        this.x = x
        this.y = y
        this.vx = vx
        this.vy = vy
    }
}

function makeParticles() {
    const res = []
    for (let i = 0; i < 1000; i++) {
        res.push(new Particle(i * 0.1, 100.0 - i * 0.1, i * 0.003 - 1.5, 1.5 - i * 0.003))
    }
    return res
}

function step(particles) {
    for (const p of particles) {
        p.x += p.vx
        p.y += p.vy
        if (p.x < 0 || p.x > 100) p.vx = -p.vx
        if (p.y < 0 || p.y > 100) p.vy = -p.vy
    }
}

function run() {
    const particles = makeParticles()
    for (let i = 0; i < 200; i++) {
        step(particles)
    }
    let sum = 0
    for (const p of particles) {
        sum += p.x * p.y
    }
    return sum.toFixed(3)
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
