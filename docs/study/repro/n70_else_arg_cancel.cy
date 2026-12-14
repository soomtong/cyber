global in_fiber bool = false

fn tick():
    if in_fiber:
        suspend

fn ev(k int) -> int:
    tick()
    return k

fn es(k int) -> str:
    return 's'.repeat(k)

fn id3(a int, v str, b int) -> str:
    return v

fn b1():
    var l0 ?str = es(57)
    var l4 str = id3(-42, (l0 ?else 'abc'), ev(81))

fn b2():
    var l0 ?str = es(57)
    q := [3]int{1, 2, 3}
    if q[ev(1)] < 5:
        return

fn b3():
    var l0 str = es(57)
    var l4 str = id3(-42, l0, ev(81))

fn drive(name str, f fn() -> void):
    fb := fiber f()
    in_fiber = true
    _ = fb.resume()
    c := fb.cancel()
    in_fiber = false
    print(name)

drive('b1', b1)
drive('b2', b2)
drive('b3', b3)
