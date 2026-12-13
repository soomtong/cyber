-- A string inside an interpolation (`'%{f('}')}'`) does not end the interpolation for the name count (0.5.11 review).
fn f(s str) -> str:
    return s
fn main():
    s1 := []str{'a'.repeat(30)}
    s2 := []str{'b'.repeat(30)}
    var t &str = &s1[0]
    var keep &str = &s1[0]
    for 0..2 |i|:
        if i == 1:
            keep = if ('%{f('}')}' == '}') t else t
        if i == 0:
            t = &s2[0]
    s2 = {}
    print(keep.*)

--cytest: error
--CompileError: `t` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop uses `t` again: the next iteration would use that borrow before the checker sees it. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():13:17:
--            t = &s2[0]
--                ^~~~~~
--
