'use strict'

// The same work as lines.cy.
function makeLog() {
    const lines = []
    let seed = 1
    for (let i = 0; i < 20_000; i++) {
        seed = seed * 16807 % 2147483647
        const status = seed % 10 === 0 ? 404 : 200
        lines.push(`GET /item/${seed % 500} ${status} ${seed % 100000}`)
    }
    return lines.join('\n')
}

function run(log) {
    let ok = 0
    let failed = 0
    let bytes = 0
    for (const line of log.split('\n')) {
        const fields = line.split(' ')
        if (parseInt(fields[2], 10) === 200) {
            ok += 1
            bytes += parseInt(fields[3], 10)
        } else {
            failed += 1
        }
    }
    return `${ok} ${failed} ${bytes}`
}

const log = makeLog()

const times = []
let result
for (let round = 0; round < 10; round++) {
    const start = performance.now()
    result = run(log)
    times.push(performance.now() - start)
}

console.log(`time: ${times[0]}`)
console.log(`best: ${Math.min(...times)}`)
console.log(result)
