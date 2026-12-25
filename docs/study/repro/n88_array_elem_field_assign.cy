-- N-88 remaining: element field of a value-array call result
type P:
    a int
fn two() -> [2]P:
    return [2]P{P{a: 1}, P{a: 2}}
two()[0].a = 3
print('accepted')
