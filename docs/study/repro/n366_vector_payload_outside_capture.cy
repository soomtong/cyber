-- N-366: a borrow into a case payload of a vector element outside a `switch` capture has no mark. The switch value
-- keeps the capture (`p := switch arr[0]: case .s |&x| => x`) past the case, so `arr.reverse()` leaves `p` on another case.
-- Expected: a panic. Actual: 'Retaining untracked heap object'. Same for `p := pay(&arr[0])` and `g(&arr[0].!s, &arr)`.
type C2 enum:
    case s str
    case n int

fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    K := 'zzz'
    p := switch arr[0]:
        case .s |&x| => x
        else => &K
    arr.reverse()
    print(p.*)
