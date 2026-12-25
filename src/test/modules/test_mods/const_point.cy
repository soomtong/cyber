type P:
    x int

fn (&&P) inc():
    self.x += 1

const K = P{x: 1}
