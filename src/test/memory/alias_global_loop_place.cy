use test

type H:
    xs []str
    es [][]str

global G H = H{xs: {'g', 'k'}, es: {{'a', 'b'}, {'c'}}}

type St:
    rows [][]str
    seen []str
    n int

global S St = St{rows: {{'a', 'b'}, {'c'}}, seen: {}, n: 0}

-- A loop over an element of a global's list marks that list, not the whole global (N-49).
fn rows():
    for 0..S.rows.len() |i|:
        for S.rows[i] |x|:
            S.n += 1
            S.seen.append(x)
    for S.rows[0].span() |x|:
        S.seen.append(x)
    test.eq(5, S.seen.len())

-- A name in a comment or a string after the last use of a local is no use of it.
fn last_use():
    g := &G
    test.eq(2, g.xs.len())
    G.xs = {'z'}
    test.eq('g is done', 'g is done')
    -- g.xs is not used here
    test.eq(1, G.xs.len())

rows()
last_use()

--cytest: pass
