'use strict'

// The same work as collatz.cy.
function run() {
    let longest = 0
    let longestStart = 0
    let total = 0
    for (let start = 1; start < 30_000; start++) {
        let n = start
        let steps = 0
        while (n !== 1) {
            if (n % 2 === 0) {
                n = n / 2
            } else {
                n = n * 3 + 1
            }
            steps += 1
        }
        total += steps
        if (steps > longest) {
            longest = steps
            longestStart = start
        }
    }
    return `${longestStart} ${longest} ${total}`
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
