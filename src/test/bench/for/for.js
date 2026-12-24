'use strict'

function run() {
    const arr = []
    for (let i = 0; i < 1_000_000; i++) {
        arr.push(i)
    }
    let sum = 0
    for (const i of arr) {
        sum += i
    }
    return String(sum)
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
