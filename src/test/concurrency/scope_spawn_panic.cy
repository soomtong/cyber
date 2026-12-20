fn boom(n int) -> int:
    if n > 0:
        panic('boom')
    return n

fn run() -> !void:
    scope |s|:
        -- The future is dropped: the panic comes at the join.
        _ = s.spawn(boom, {1})

run()!

--cytest: panic
--panic: Spawned thread panicked: boom
--
--[trace]
--@MainPath():7:5 run:
--    scope |s|:
--    ^
--@MainPath():11:1 main:
--run()!
--^
--