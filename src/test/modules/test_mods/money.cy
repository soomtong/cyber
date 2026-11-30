-- A newtype whose field is private: other modules make it with `of` and read it with `value`.
type Cents(-int):
    with Borrow[`+`, `-`, `<`]

fn Cents :: of(n int) -> ?Cents:
    if n < 0: return none
    return Cents{n}

fn (&Cents) value() -> int:
    return self.0
