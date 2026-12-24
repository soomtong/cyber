'use strict'

// The same work as shapes.cy.
class Square {
    constructor(side) { this.side = side }
    area() { return this.side * this.side }
}

class Rect {
    constructor(w, h) { this.w = w; this.h = h }
    area() { return this.w * this.h }
}

class Circle {
    constructor(r) { this.r = r }
    area() { return 3.0 * this.r * this.r }
}

function makeShapes() {
    const shapes = []
    for (let i = 0; i < 1000; i++) {
        const n = i % 10
        if (i % 3 === 0) {
            shapes.push(new Square(n))
        } else if (i % 3 === 1) {
            shapes.push(new Rect(n, 2))
        } else {
            shapes.push(new Circle(n))
        }
    }
    return shapes
}

function run(shapes) {
    let sum = 0
    for (let i = 0; i < 300; i++) {
        for (const shape of shapes) {
            sum += shape.area()
        }
    }
    return sum.toFixed(1)
}

const shapes = makeShapes()

const times = []
let result
for (let round = 0; round < 10; round++) {
    const start = performance.now()
    result = run(shapes)
    times.push(performance.now() - start)
}

console.log(`time: ${times[0]}`)
console.log(`best: ${Math.min(...times)}`)
console.log(result)
