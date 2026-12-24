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
    n := ret()[0] + ret()[1]
    -- Locals that nothing reads take no registers.
    return n + a1[0] + a2[0] + a3[0] + a4[0] + a5[0] + a6[0] + a7[0]
