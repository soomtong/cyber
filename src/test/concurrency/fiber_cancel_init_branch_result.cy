use test

-- A branch result (`!else`, `?else`, an `if` expression, `or`) given to a field of a struct literal or to an
-- argument is destructed when the fiber is cancelled in a later field or argument. A box (`^T{...}`) is made after
-- its fields: a cancel in a field's call leaves no box behind.

global log str = ''

type Res:
    id int

fn (&Res) @deinit():
    log += 'd%{self.id} '

fn susp() -> int:
    suspend
    return 1

fn rget(id int) -> !^Res:
    return ^Res{id: id}

fn oget(id int) -> ?^Res:
    return ^Res{id: id}

type W:
    b ^Res
    n int

type Big:
    a int
    c ^Res

type WB:
    b Big
    n int

fn rbig(id int) -> !Big:
    return Big{a: 1, c: ^Res{id: id}}

fn take(a ^Res, n int):
    pass

fn work(k int):
    switch k:
        case 0:
            w := W{b: rget(1) !else panic('x'), n: susp()}
        case 1:
            take(rget(2) !else panic('x'), susp())
        case 2:
            w := W{b: oget(3) ?else panic('x'), n: susp()}
        case 3:
            w := W{b: if (k > 0) ^Res{id: 4} else ^Res{id: 5}, n: susp()}
        case 4:
            w := WB{b: rbig(6) !else panic('x'), n: susp()}
        case 5:
            r := ^Res{id: susp() + 8}
        else:
            xs := []^Res{rget(7) !else panic('x'), oget(8) ?else panic('x'), ^Res{id: susp() + 8}}
    log += 'done'

for 0..7 |k|:
    f := fiber work(k)
    _ = f.resume()
    test.eq(true, f.cancel())
test.eq('d1 d2 d3 d4 d6 d8 d7 ', log)

--cytest: pass
