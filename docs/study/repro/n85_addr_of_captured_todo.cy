-- Pre-existing (both paths): the address of a captured `^T` variable itself fails with 'TODO: captured'.
fn rdpp(p &^int) -> int:
    return p.*.*

fn addr() -> int:
    n := ^10
    f := fn() -> int:
        return rdpp(&n)
    return f()
print(addr())
