-- 고침(2026-12-23, 0.5.14 뒤): 모든 N에서 약 52 ms
-- N fibers of one scope sleep 50 ms each. 0.5.10: about 52 ms for every N. 0.5.13: grows with N squared.
use time

fn nap(ms int) -> !void:
    time.sleep(time.millis(ms))

fn run(n int) -> !int:
    t0 := time.monotonic()
    scope |s|:
        for 0..n:
            s.start(nap, {50})
    return (time.monotonic() - t0).millis()

for {250, 500, 1000, 2000, 4000} |n|:
    print('%{n} fibers x sleep 50 ms: %{run(n)!} ms')
