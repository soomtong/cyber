'use strict'

// The same work as build.cy.
function run() {
    const parts = []
    for (let i = 0; i < 50_000; i++) {
        parts.push(`item ${i} of ${i % 7}`)
    }
    const joined = parts.join(', ')
    return `${joined.length} ${joined.split('7').length - 1}`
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
