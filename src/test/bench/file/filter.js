'use strict'

const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')

// The same work as filter.cy.
function run(src, dst) {
    const kept = []
    for (const line of fs.readFileSync(src, 'utf8').split('\n')) {
        if (line.includes('error')) {
            kept.push(line)
        }
    }
    fs.writeFileSync(dst, kept.join('\n'))
    return `${kept.length} ${fs.readFileSync(dst, 'utf8').length}`
}

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cyber-bench-'))
const src = path.join(dir, 'in.log')
const dst = path.join(dir, 'out.log')
process.on('exit', () => fs.rmSync(dir, { recursive: true }))
const lines = []
for (let i = 0; i < 50_000; i++) {
    lines.push(i % 7 === 0 ? `${i} error: disk is full` : `${i} info: request done`)
}
fs.writeFileSync(src, lines.join('\n'))

const times = []
let result
for (let round = 0; round < 10; round++) {
    const start = performance.now()
    result = run(src, dst)
    times.push(performance.now() - start)
}

console.log(`time: ${times[0]}`)
console.log(`best: ${Math.min(...times)}`)
console.log(result)
