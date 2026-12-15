fn adder(n int) -> Func[fn(int) -> int]:
    return |x| x + n

fn swap_u(f &&Func[fn(int) -> int], x int) -> int:
    f.* = adder(1000)
    return x

fn order_u(x int) -> int:
    var f Func[fn(int) -> int] = adder(1)
    return f(swap_u(&&f, x))

print(order_u(5))
