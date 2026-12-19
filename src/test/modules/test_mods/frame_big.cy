-- A template function whose frame is too large (`modules/frame_too_large_template_error.cy`).

fn ret() -> [8191]int:
    var a [8191]int = undef
    return a

fn g(x %T) -> int:
    var a1 [8191]int = undef
    var a2 [8191]int = undef
    var a3 [8191]int = undef
    var a4 [8191]int = undef
    var a5 [8191]int = undef
    var a6 [8191]int = undef
    var a7 [8191]int = undef
    return ret()[0] + ret()[1]
