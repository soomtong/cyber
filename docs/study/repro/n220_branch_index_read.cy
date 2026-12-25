-- N-220. A local that keeps the borrow of an `if` expression also reads the index of the value that was not taken.
fn main():
    xs := [][]str{{'a'.concat('!')}}
    d := 'd'.concat('!')
    i := 9
    o := if (i < 1) &xs[i][0] else &d
    print(o.*)              -- never reached: 'The index 9 is out of bounds.'
