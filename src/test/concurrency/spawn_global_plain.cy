use t 'test'

-- A global without heap values is shared with spawned threads.
global count int = 3
global names []str = {'a'}

type Pt:
    x int
    y int

global origin Pt = {x: 1, y: 2}

fn work(n int) -> int:
    count += 10
    return n + count + origin.x

fn total(list []str) -> int:
    sum := 0
    for list |&s|:
        sum += s.len()
    return sum

names << 'bc'
f := spawn work(4)
t.eq(f.await(), 18)
t.eq(count, 13)

-- A global that holds heap values goes to the thread as an argument.
g := spawn total(names)
t.eq(g.await(), 3)
t.eq(names.len(), 2)

--cytest: pass
