'use strict'

// The same work as count.cy.
function makeText() {
    const words = []
    let seed = 1
    for (let i = 0; i < 200_000; i++) {
        seed = seed * 16807 % 2147483647
        words.push(`word${seed % 5000}`)
    }
    return words.join(' ')
}

function run(text) {
    const counts = new Map()
    for (const word of text.split(' ')) {
        counts.set(word, (counts.get(word) ?? 0) + 1)
    }
    const byCount = new Map()
    for (const n of counts.values()) {
        byCount.set(n, (byCount.get(n) ?? 0) + 1)
    }
    let sum = 0
    for (const [n, wordsWithN] of byCount) {
        sum += n * wordsWithN
    }
    return `${counts.size} ${byCount.size} ${sum}`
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
