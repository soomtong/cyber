'use strict'

// The same work as roundtrip.cy.
function makeText() {
    const items = []
    for (let i = 0; i < 5000; i++) {
        items.push(`{"id":${i},"name":"item ${i}","active":${i % 3 === 0},"price":${i}.5,"tags":["a","b"]}`)
    }
    return `[${items.join(',')}]`
}

function run(text) {
    const doc = JSON.parse(text)
    let sum = 0
    for (const item of doc) {
        if (item.active) {
            sum += item.id
        }
    }
    return `${sum} ${JSON.stringify(doc).length}`
}

const text = makeText()

const times = []
let result
for (let round = 0; round < 10; round++) {
    const start = performance.now()
    result = run(text)
    times.push(performance.now() - start)
}

console.log(`time: ${times[0]}`)
console.log(`best: ${Math.min(...times)}`)
console.log(result)
