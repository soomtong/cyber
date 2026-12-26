-- `m[k][0] += v` computes the value once, before the list is held, and checks the write.
fn f(s str) -> str:
    print('f')
    return s
fn main():
    xs := []str{'a%{1}', 'b'}
    m := Map[str, []str]{}
    m['k1'] = xs
    key := 'k%{1}'
    m[key][0] += f('z')
    m[key][1] += 'y'
    print(xs)
    r := &xs[0]
    m[key][0] += 'w'
    print(r.*)

--cytest: panic
--panic: Cannot change `m[key][0]` while a local borrows `xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:5 main:
--    m[key][0] += 'w'
--    ^
--@MainPath(): main
