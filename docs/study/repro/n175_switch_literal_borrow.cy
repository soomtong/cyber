-- N-175: `gh.xs = {}`에서 panic해야 한다. 빌림을 담은 리터럴을 바로 `switch`하면 빌린 자리를 표시하지 않는다
type V enum:
    case r &int
    case n int
type H:
    with NoCopy
    xs []int
global gh ^H = ^H{xs: {7, 8}}
fn g(h ^H):
    switch V.r(&h.xs[0]):
        case .r |r|:
            gh.xs = {}
            print(r.*)
        else: pass
g(gh)
