'use strict'

// The same work as log.cy.
function makeLines() {
    const lines = []
    let seed = 1
    for (let i = 0; i < 5000; i++) {
        seed = seed * 16807 % 2147483647
        const status = seed % 10 === 0 ? 404 : 200
        lines.push(`10.0.0.${seed % 250} - - "GET /item/${i} HTTP/1.1" ${status} ${seed % 9999}`)
    }
    return lines
}

function run(lines, re) {
    let ok = 0
    let bytes = 0
    for (const line of lines) {
        const m = re.exec(line)
        if (m === null) continue
        if (m[3] === '200') {
            ok += 1
            bytes += parseInt(m[4], 10)
        }
    }
    return `${ok} ${bytes}`
}

const lines = makeLines()
const re = /^(\S+) - - "(?:GET|POST) (\S+) [^"]*" (\d+) (\d+)$/

const times = []
let result
for (let round = 0; round < 10; round++) {
    const start = performance.now()
    result = run(lines, re)
    times.push(performance.now() - start)
}

console.log(`time: ${times[0]}`)
console.log(`best: ${Math.min(...times)}`)
console.log(result)
