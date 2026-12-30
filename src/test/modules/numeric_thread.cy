use numeric
use t 'test'

fn total(m numeric.Matrix) -> numeric.Vector:
    return m.sum({axis: 0})

-- An array and a view can be sent to a thread. The thread works on a copy.
m := numeric.matrix({{1, 2}, {3, 4}})
fut := spawn total(m)
t.eq('[4.0  6.0]', fut.await().text())
part := spawn total(m[1.., ..])
t.eq('[3.0  4.0]', part.await().text())

--cytest: pass