-- A fiber that is cancelled in the `@deinit` of a local, after the function marked the borrow that it returns, ends the
-- mark and releases the other locals once (N-170).
use time
type W:
    n int
fn (&&W) @deinit():
    print('w')
    time.sleep(time.millis(2000))
type H:
    with NoCopy
    xs []int
fn pick(scope h ^H) -> scope &int:
    v := ^W{n: 0}
    w := W{n: 1}
    u := 'u'.repeat(50)
    return &h.xs[w.n]
fn a(h ^H) -> !void: print(pick(h).*)
fn b() -> !void:
    time.sleep(time.millis(20))
    return error.Bad
fn go(h ^H) -> !int:
    scope |s|:
        s.start(a, {h})
        s.start(b, {})
    return 1
h := ^H{xs: {1, 2}}
print(go(h) !else 9)
h.xs = {}
print(h.xs.len())

--cytest: pass
--w
--w
--9
--0
