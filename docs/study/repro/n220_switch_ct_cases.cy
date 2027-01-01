use meta
type E enum:
    case a
    case b
    case c
    case d
    case e
    case f
    case g
    case h
    case i
    case j
    case k
    case l
    case m
    case n
    case o
    case p
    case q
global gx [][]str = {}
fn main():
    xs := [][]str{{'a'.concat('!')}, {'b'.concat('!')}}
    gx = xs
    d := 'd'.concat('!')
    for 0..3 |k|:
        t := if (k == 1) E.q else E.a
        i := if (k == 1) 9 else 1
        o := switch t:
            #for meta.enum_values(E) |T|:
                case T => if (T == E.q) &d else &xs[i][0]
        print(o.*)
    t := E.a
    i := 1
    o := switch t:
        case .a => &xs[i][0]
        else => &d
    gx[1] = {'z'.concat('?')}
    print(o.*)
