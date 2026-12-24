'use strict'

// The same work as append.cy.
function run() {
    let text = ''
    for (let i = 0; i < 50_000; i++) {
        text += 'x'
        if (i % 80 === 79) {
            text += '\n'
        }
    }
    return `${text.length} ${text.split('\n').length - 1}`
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
