use test

-- Pointers of different types in one register group (MIR coalescing, `mir_coalesce.sameLayout`, `wrapOf`): a
-- parameter `&int` with a `Ptr[int]` copy, structs of one pointer field, while the fiber's stack moves under them.

fn rec(n int) -> int:
    if n == 0: return 0
    k := 0
    while k < 1:
        k += 1
    return rec(n - 1) + k

type WP:
    p Ptr[int]
type WB:
    p &int
type WO:
    p ?&int
type WI:
    v int

-- A: param &int, local Ptr copy in the group
fn a1(p &int, d int) -> int:
    q := as[Ptr[int]] p
    r := rec(d)
    return q.* + r - d
fn a2(q Ptr[int], d int) -> int:
    p := as[&int] q
    r := rec(d)
    return p.* + r - d
#[inline]
fn usep(p &int, n int) -> int:
    return p.* + n
#[inline]
fn useq(p Ptr[int], n int) -> int:
    return p.* + n
#[inline]
fn use2(n int, p &int) -> int:
    return p.* + n
fn idp(scope p &int) -> scope &int:
    return p
fn deepp(scope p &int, d int) -> scope &int:
    if rec(d) != d: return p
    return p
#[inline]
fn use1(p &int) -> int:
    return p.*
#[inline]
fn use1q(p Ptr[int]) -> int:
    return p.*
#[inline]
fn usew(w WP, n int) -> int:
    return w.p.* + n
#[inline]
fn usewb(w WB, n int) -> int:
    return w.p.* + n
#[inline]
fn usewo(w WO, n int) -> int:
    return w.p.?.* + n
#[inline]
fn mkw(p Ptr[int]) -> WP:
    return WP{p: p}
#[inline]
fn mkwb(scope p &int) -> scope WB:
    return WB{p: p}

fn b1(d int) -> int:
    x := 42
    return usep(&x, rec(d)) - d
fn b2(d int) -> int:
    x := 42
    return useq(*x, rec(d)) - d
fn b3(d int) -> int:
    x := 42
    return use2(rec(d), &x) - d
fn b4(d int) -> int:
    x := 42
    return use1(deepp(&x, d))
fn b5(d int) -> int:
    x := 42
    return use1q(as[Ptr[int]] deepp(&x, d))
fn b6(d int) -> int:
    x := 42
    return usep(idp(&x), rec(d)) - d
fn b7(d int) -> int:
    x := 42
    return usep(as[&int] *x, rec(d)) - d
fn b8(d int) -> int:
    x := 42
    return useq(as[Ptr[int]] idp(&x), rec(d)) - d
-- wrap struct with pointer
fn c1(d int) -> int:
    x := 42
    q := *x
    w := WP{p: q}
    r := rec(d)
    return w.p.* + q.* + r - d
fn c2(q Ptr[int], d int) -> int:
    w := WP{p: q}
    r := rec(d)
    return w.p.* + r - d
fn c3(p &int, d int) -> int:
    w := WB{p: p}
    r := rec(d)
    return w.p.* + r - d
fn c4(d int) -> int:
    x := 42
    return usew(mkw(*x), rec(d)) - d
fn c5(d int) -> int:
    x := 42
    return usewb(mkwb(&x), rec(d)) - d
fn c6(p &int, d int) -> int:
    return usewb(mkwb(p), rec(d)) - d
fn c7(p &int, d int) -> int:
    w := WO{p: p}
    r := rec(d)
    return usewo(w, r) - d
fn c8(w WP, d int) -> int:
    q := w.p
    w2 := WP{p: q}
    r := rec(d)
    return w2.p.* + r - d
fn c9(w WB, d int) -> int:
    p := w.p
    r := rec(d)
    return use1(p) + r - d
-- int that looks like a stack address in a wrap struct sharing with a pointer?
fn c10(d int) -> int:
    x := 42
    a := as[int] *x
    w := WI{v: a}
    r := rec(d)
    return if (w.v == a) 1 else 0 + r - d

fn work(out ^int, k int) -> void:
    x := 42
    d := 20000
    out.* = switch k:
        case 0 => a1(&x, d)
        case 1 => a2(*x, d)
        case 2 => b1(d)
        case 3 => b2(d)
        case 4 => b3(d)
        case 5 => b4(d)
        case 6 => b5(d)
        case 7 => b6(d)
        case 8 => b7(d)
        case 9 => b8(d)
        case 10 => c1(d)
        case 11 => c2(*x, d)
        case 12 => c3(&x, d)
        case 13 => c4(d)
        case 14 => c5(d)
        case 15 => c6(&x, d)
        case 16 => c7(&x, d)
        case 17 => c8(WP{p: *x}, d)
        case 18 => c9(WB{p: &x}, d)
        case 19 => c10(d)
        else => -1

res := ''
for 0..20 |k|:
    out := ^0
    f := fiber work(out, k)
    _ = f.resume()
    res = res + '%{k} %{out.*};'
test.eq(res, '0 42;1 42;2 42;3 42;4 42;5 42;6 42;7 42;8 42;9 42;10 84;11 42;12 42;13 42;14 42;15 42;16 42;17 42;18 42;19 1;')

--cytest: pass
