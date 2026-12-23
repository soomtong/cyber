-- The stack of a fiber that started others moves while they borrow from it, also through a nested scope (N-144).
use time
fn rec(n int) -> int:
    if n == 0: return 0
    return 1 + rec(n - 1)
fn rd(p &[]int, ms int) -> !void:
    time.sleep(time.millis(ms))
    print(p[0])
fn rd2(p &[]int, ms int) -> !void:
    scope |s|:
        s.start(rd, {p, ms})
        _ = rec(500)
fn borrow(n int) -> !void:
    xs := []int{7}
    scope |s|:
        s.start(rd2, {&xs, 1})
        s.start(rd, {&xs, 30})
        time.sleep(time.millis(5))
        print(rec(n))
borrow(2000)!
scope |s|: s.start(borrow, {3000})

--cytest: pass
--2000
--7
--7
--3000
--7
--7
