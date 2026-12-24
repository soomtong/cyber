'use strict'

// The same work as records.cy.
function makeRecords() {
    const res = []
    let seed = 1
    for (let i = 0; i < 20_000; i++) {
        seed = seed * 16807 % 2147483647
        res.push({ name: `user${seed}`, score: seed % 100 })
    }
    return res
}

function run(records) {
    const sorted = records.slice()
    sorted.sort((a, b) => b.score - a.score || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))
    return `${sorted[0].name} ${sorted[10000].name} ${sorted[19999].name}`
}

const records = makeRecords()

const times = []
let result
for (let round = 0; round < 10; round++) {
    const start = performance.now()
    result = run(records)
    times.push(performance.now() - start)
}

console.log(`time: ${times[0]}`)
console.log(`best: ${Math.min(...times)}`)
console.log(result)
