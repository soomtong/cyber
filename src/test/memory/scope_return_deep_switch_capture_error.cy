-- A `scope` function can not return the capture of a `switch` on a choice that holds a borrow behind another
-- reference (N-42).
type H:
    xs []str
    next ?^H

type Ref enum:
    case one &str
    case none

fn pick(scope hr &^H) -> scope &str:
    e := Ref.one(&hr.next.?.xs[0])
    return switch e:
        case .one |p| => p
        case .none => &hr.xs[0]

h := ^H{xs={'b'}, next=^H{xs={'a'}, next=none}}
print(pick(&h).*)

--cytest: error
--CompileError: Can not return a borrow of a place behind `p`. A `scope` function returns borrows of places in `hr` or behind the reference that `hr` is or points to: the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():13:5:
--    return switch e:
--    ^~~~~~~~~~~~~~~~
--
