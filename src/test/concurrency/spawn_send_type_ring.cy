use t 'test'

-- Types that hold each other in a ring longer than three, as the nodes of a syntax tree do, can be sent. The check of
-- `spawn` walks the types once, and takes a type that it has seen already as sendable there.
type Expr enum:
    case num   int
    case call  Call
    case block Block

type Call:
    name str
    args []Expr

type Block:
    stmts Array[Stmt]

type Stmt enum:
    case expr Expr
    case decl Decl

type Decl:
    name  str
    value ?Expr
    attrs Map[str, Attr]

type Attr:
    args []Expr

fn parse(n int) -> Expr:
    stmts := Array[Stmt]{}
    stmts.append(Stmt.decl(Decl{name: 'x', value: Expr.num(n), attrs: {}}))
    stmts.append(Stmt.expr(Expr.call(Call{name: 'print', args: {Expr.num(n + 1)}})))
    return Expr.block(Block{stmts: move stmts})

fn count(e &Expr) -> int:
    switch e.*:
        case .num:
            return 1
        case .call |&c|:
            n := 1
            for c.args |&a|:
                n += count(a)
            return n
        case .block |&b|:
            n := 1
            for b.stmts |&s|:
                switch s.*:
                    case .expr |&x|:
                        n += count(x)
                    case .decl |&d|:
                        n += 1 + d.name.len()
            return n

-- The tree goes over as an argument too. It holds a list, so it is `NoCopy` and moves into the call.
fn total(e Expr) -> int:
    return count(&e)

tree := spawn parse(7).await()
t.eq(5, count(&tree))
t.eq(5, spawn total(move tree).await())

-- A ring of six records through slices.
type R0:
    xs []R1
type R1:
    xs []R2
type R2:
    xs []R3
type R3:
    xs []R4
type R4:
    xs []R5
type R5:
    xs []R0
    tag str

fn ring() -> R0:
    return R0{xs: {R1{xs: {R2{xs: {}}}}}}

t.eq(1, spawn ring().await().xs[0].xs.len())

-- A ring of ten, longer than the eight types that one step of the check looks at.
type L0:
    xs Array[L1]
type L1:
    xs Array[L2]
type L2:
    xs Array[L3]
type L3:
    xs Array[L4]
type L4:
    xs Array[L5]
type L5:
    xs Array[L6]
type L6:
    xs Array[L7]
type L7:
    xs Array[L8]
type L8:
    xs Array[L9]
type L9:
    xs Array[L0]

fn long_ring() -> L0:
    return L0{xs: {}}

t.eq(0, spawn long_ring().await().xs.len())

-- Six types that each hold all the others. Each type is checked once, so the check stays small.
type K0:
    f1 Array[K1]
    f2 Array[K2]
    f3 Array[K3]
    f4 Array[K4]
    f5 Array[K5]
    tag str
type K1:
    f0 Array[K0]
    f2 Array[K2]
    f3 Array[K3]
    f4 Array[K4]
    f5 Array[K5]
    tag str
type K2:
    f0 Array[K0]
    f1 Array[K1]
    f3 Array[K3]
    f4 Array[K4]
    f5 Array[K5]
    tag str
type K3:
    f0 Array[K0]
    f1 Array[K1]
    f2 Array[K2]
    f4 Array[K4]
    f5 Array[K5]
    tag str
type K4:
    f0 Array[K0]
    f1 Array[K1]
    f2 Array[K2]
    f3 Array[K3]
    f5 Array[K5]
    tag str
type K5:
    f0 Array[K0]
    f1 Array[K1]
    f2 Array[K2]
    f3 Array[K3]
    f4 Array[K4]
    tag str

fn dense() -> K0:
    return K0{f1: {}, f2: {}, f3: {}, f4: {}, f5: {}, tag: 'k'}

t.eq('k', spawn dense().await().tag)

--cytest: pass
