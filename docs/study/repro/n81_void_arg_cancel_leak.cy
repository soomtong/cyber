global log int = 0
type E:
    s str
fn (&E) @deinit():
    log += 1
fn mk(name str) -> E:
    return E{s: name + '-long-padding-padding-padding'}
fn tick() -> void:
    log += 100
fn tickI() -> int:
    log += 100
    return 1
fn susp(k int) -> void:
    if k == 0:
        suspend
        return
    susp(k - 1)
fn take(a E, v void, w void) -> void:
    log += 1000
fn takeI(a E, v void, b E, w int) -> void:
    log += 1000
fn f4():
    takeI(mk('a'), susp(1), mk('b'), tickI())
fb := fiber f4()
_ = fb.resume()
print(log)
_ = fb.cancel()
print(log)
