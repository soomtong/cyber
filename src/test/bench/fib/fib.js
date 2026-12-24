'use strict'

function fib(n) {
    return n < 2 ? n : fib(n - 1) + fib(n - 2)
}

function run() {
    return String(fib(30))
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
