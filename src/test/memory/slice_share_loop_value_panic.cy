-- A loop with a value capture over a local list marks its elements, so writing one through a copy panics (N-56).
fn main():
    xs := []str{'a%{1}', 'b%{1}'}
    ys := xs
    for xs |x|:
        ys[0] = 'z%{1}'
        print(x)

--cytest: panic
--panic: Cannot change `ys[0]` while a call or a loop up the stack borrows `xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():6:9 main:
--        ys[0] = 'z%{1}'
--        ^
--@MainPath(): main
