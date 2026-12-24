'use strict'

// The same work as closure.cy.
function run(steps) {
    let x = 0
    for (let i = 0; i < 100_000; i++) {
        for (const step of steps) {
            x = step(x)
        }
    }
    return String(x)
}

const steps = [1, 2, 3, 4].map((k) => (x) => x + k)

const times = []
let result
for (let round = 0; round < 10; round++) {
    const start = performance.now()
    result = run(steps)
    times.push(performance.now() - start)
}

console.log(`time: ${times[0]}`)
console.log(`best: ${Math.min(...times)}`)
console.log(result)
