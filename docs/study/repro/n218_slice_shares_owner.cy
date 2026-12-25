-- N-218. A slice of a list shares the buffer of the list, but a borrow through it has another owner.
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    k := mk('junk2')
    print('%{o.s} %{k.s}')        -- the element that `o` borrows is freed

fn main():
    xs := [][]It{{mk('a')}, {mk('b')}}
    show(&xs[1..2][0][0], &&xs[1])
