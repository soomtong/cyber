use test

-- After the last use of a borrowed element of a span, the owner can change (N-45).
xs := {'a'.repeat(30)}
r := &xs.span()[0]
test.eq('a'.repeat(30), r.*)
xs = {'zz'}
test.eq('zz', xs[0])

fn first(s [&]str) -> int:
    e := &s[0]
    return e.len()

test.eq(2, first(xs.span()))

ys := {1, 2, 3}
sp := ys.span()
sp[1] = 20
p := &sp[0]
test.eq(1, p.*)
ys.append(4)
test.eq(4, ys.len())

-- An element of a span local of an inner block can be kept outside it: it is in what the span borrows.
rows := {{3, 1}, {7, 2}}
best := &rows[0][0]
for 0..rows.len() |i|:
    row := rows[i].span()
    for 0..row.len() |j|:
        if row[j] > best.*:
            best = &row[j]
test.eq(7, best.*)

--cytest: pass
