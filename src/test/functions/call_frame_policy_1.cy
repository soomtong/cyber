use test

-- A generated program whose frame near the 65535 register limit (`t1`) does not fit with the first register policy
-- of the MIR generator (`mir_bc.policies`, plan M4c): the function's code is taken back and given registers again.
-- The results are those of the removed tree generator.

type S:
    a int
    b int
    c int

type M:
    pad [8000]int
    x int

global gi int = 2
global gs S = S{a: 1, b: 2, c: 3}
global gm M = mkm(5)

fn h1(a int) -> int:
    r := a
    for 0..2 |i|:
        r = (r * 3 + i) % 9973
    return r

fn h2(a int, b int) -> int:
    r := a
    for 0..2 |i|:
        r = (r * 5 + b + i) % 9973
    return r

fn hg(a int) -> int:
    for 0..1 |i|:
        gi = (gi * 7 + a + i) % 9973
    return gi

fn hs(s S, v int) -> int:
    r := v
    for 0..1 |i|:
        r = (s.a + s.b * 2 + s.c * 3 + r) % 9973
    return r

fn mks(a int) -> S:
    r := S{a: a, b: a + 1, c: a + 2}
    for 0..1 |i|:
        r.b = (r.b + i) % 9973
    return r

fn hss(s S, t S, v int) -> S:
    r := S{a: s.a, b: t.b, c: v}
    for 0..1 |i|:
        r.a = (s.a + t.c + v + i) % 9973
    return r

fn mkm(x int) -> M:
    r := M{pad: undef, x: x}
    for 0..1 |i|:
        r.x = (r.x + i) % 9973
    return r

fn hm(m M, v int) -> int:
    r := v
    for 0..1 |i|:
        r = (m.x * 3 + r) % 9973
    return r

fn hmm(a M, s S, b M, v int) -> int:
    r := v
    for 0..1 |i|:
        r = (a.x * 3 + b.x * 5 + s.b + r) % 9973
    return r

fn idm(m M) -> M:
    r := m
    for 0..1 |i|:
        r.x = (r.x + 1) % 9973
    return r

fn h4(a int, s S, b int, t S) -> int:
    r := a
    for 0..1 |i|:
        r = (a + s.a * 3 + b * 5 + t.c * 7) % 9973
    return r

fn bump(p Ptr[int]) -> int:
    for 0..1 |i|:
        p.* = (p.* + 1) % 9973
    return p.*

fn small(a int, b int) -> int:
    return (a + b * 2) % 9973

fn smalls(s S, v int) -> int:
    return (s.a + s.c + v) % 9973

fn t0(x int, s S, m M, o ?int) -> int:
    a1 := [4]int{x, x, 3, 4}
    s.c = 5
    s.b = x
    s2 := hss(mks(hmm(mkm(4), mks(0), mkm(0), 6)), s, o.?)
    i3 := h4(x, s, m.x, s)
    i4 := gi
    _ = bump(&i3)
    i3 = h1(i3)
    i5 := m.x
    s6 := s2
    _ = bump(&i4)
    s7 := hss(gs, gs, smalls(hss(gs, s, 2), hm(gm, 0)))
    i8 := smalls(hss(s6, s2, h1(4)), hmm(gm, s2, mkm(2), h1(8)))
    if m.x % 2 == 0:
        s.c = s2.a
        gs.b = h1(s.a)
        i9 := x
    else:
        m10 := mkm((o ?else 3))
        i11 := 5
        for 0..1 |k12|:
            gi = h4(gi, s7, s6.a, s6)
            i8 = i4
            i13 := gs.a
            i8 = (x + k12) % 9973
    i8 = i3
    gs.b = i4
    i14 := i5
    s15 := hss(s6, mks(hg(2)), i3)
    s16 := mks(s7.c)
    _ = bump(&i4)
    x = ((8 + h1(s16.c)) % 9973)
    s17 := gs
    m18 := mkm(((((3 + 6) % 9973) + ((6 + 9) % 9973)) % 9973))
    m19 := idm(mkm(hs(mks(0), 4)))
    s20 := gs
    i21 := h4(h4(i5, hss(mks(4), mks(7), 4), hs(mks(0), 5), s2), S{a: i14, b: small(5, 7), c: gs.c}, 2, hss(gs, s6, gi))
    i4 = h4(hmm(mkm(3), S{a: 2, b: 8, c: 3}, mkm(2), s15.c), s15, s7.b, mks(gi))
    s22 := mks(8)
    i8 = h1(hs(mks(0), x))
    s23 := s
    gi = o.?
    i24 := gm.x
    i21 = i14
    _ = bump(&i14)
    i25 := 7
    i26 := m.x
    m27 := mkm(h4(hs(mks(4), 1), gs, h1(9), gs))
    _ = bump(&x)
    i28 := small(hmm(m27, gs, m19, hm(m19, 2)), 4)
    i3 = smalls(hss(s6, mks(8), i8), small(gi, h2(7, 5)))
    i29 := 0
    _ = bump(&i24)
    _ = bump(&i3)
    m30 := m27
    for 0..2 |k31|:
        if m27.x % 2 == 0:
            m32 := m27
            s16 = s
            i33 := s22.b
        s34 := hss(s, mks(hg(6)), 8)
        i29 = i3
        i4 = (4 + k31) % 9973
    _ = bump(&i29)
    p35 := &i21
    i36 := 9
    i14 = s.b
    i28 = hmm(gm, hss(gs, mks(7), o.?), m19, gi)
    s37 := S{a: gi, b: a1[x % 4], c: i26}
    p38 := &i3
    i39 := o.?
    i40 := a1[i14 % 4]
    i41 := hs(s2, i8)
    m.x = h1(gs.a)
    i42 := small(gi, gi)
    s22.c = o.?
    i43 := small(i4, 5)
    i44 := gs.c
    i45 := p38.*
    i46 := 4
    gs.c = i25
    i47 := hmm(m27, s7, mkm(a1[i28 % 4]), s15.a)
    i48 := p35.*
    s49 := s6
    s37 = s37
    gi = h1(h4(((3 + 5) % 9973), S{a: 4, b: 0, c: 9}, 9, mks(9)))
    if h2(i29, h1(o.?)) % 2 == 0:
        for 0..2 |k50|:
            a51 := [4]int{hmm(mkm(2), s16, gm, 5), smalls(mks(9), 6), 3, 4}
            gi = gs.c
            i48 = gs.b
            i52 := hg(p38.*)
            m53 := idm(m18)
            i14 = (gi + k50) % 9973
        i54 := (o ?else 3)
    else:
        s55 := gs
        i56 := gs.a
    gi = 0
    acc := 0
    acc = (acc * 31 + x) % 1000003
    acc = (acc * 31 + i4) % 1000003
    acc = (acc * 31 + i5) % 1000003
    acc = (acc * 31 + i8) % 1000003
    acc = (acc * 31 + i14) % 1000003
    acc = (acc * 31 + i24) % 1000003
    acc = (acc * 31 + i25) % 1000003
    acc = (acc * 31 + i26) % 1000003
    acc = (acc * 31 + i28) % 1000003
    acc = (acc * 31 + i29) % 1000003
    acc = (acc * 31 + i36) % 1000003
    acc = (acc * 31 + i39) % 1000003
    acc = (acc * 31 + i40) % 1000003
    acc = (acc * 31 + i41) % 1000003
    acc = (acc * 31 + i42) % 1000003
    acc = (acc * 31 + i43) % 1000003
    acc = (acc * 31 + i44) % 1000003
    acc = (acc * 31 + i45) % 1000003
    acc = (acc * 31 + i46) % 1000003
    acc = (acc * 31 + i47) % 1000003
    acc = (acc * 31 + i48) % 1000003
    acc = (acc * 31 + p35.*) % 1000003
    acc = (acc * 31 + p38.*) % 1000003
    acc = (acc * 31 + s.a) % 1000003
    acc = (acc * 31 + s.b) % 1000003
    acc = (acc * 31 + s.c) % 1000003
    acc = (acc * 31 + s2.a) % 1000003
    acc = (acc * 31 + s2.b) % 1000003
    acc = (acc * 31 + s2.c) % 1000003
    acc = (acc * 31 + s6.a) % 1000003
    acc = (acc * 31 + s6.b) % 1000003
    acc = (acc * 31 + s6.c) % 1000003
    acc = (acc * 31 + s7.a) % 1000003
    acc = (acc * 31 + s7.b) % 1000003
    acc = (acc * 31 + s7.c) % 1000003
    acc = (acc * 31 + s15.a) % 1000003
    acc = (acc * 31 + s15.b) % 1000003
    acc = (acc * 31 + s15.c) % 1000003
    acc = (acc * 31 + s16.a) % 1000003
    acc = (acc * 31 + s16.b) % 1000003
    acc = (acc * 31 + s16.c) % 1000003
    acc = (acc * 31 + s17.a) % 1000003
    acc = (acc * 31 + s17.b) % 1000003
    acc = (acc * 31 + s17.c) % 1000003
    acc = (acc * 31 + s20.a) % 1000003
    acc = (acc * 31 + s20.b) % 1000003
    acc = (acc * 31 + s20.c) % 1000003
    acc = (acc * 31 + s22.a) % 1000003
    acc = (acc * 31 + s22.b) % 1000003
    acc = (acc * 31 + s22.c) % 1000003
    acc = (acc * 31 + s23.a) % 1000003
    acc = (acc * 31 + s23.b) % 1000003
    acc = (acc * 31 + s23.c) % 1000003
    acc = (acc * 31 + s37.a) % 1000003
    acc = (acc * 31 + s37.b) % 1000003
    acc = (acc * 31 + s37.c) % 1000003
    acc = (acc * 31 + s49.a) % 1000003
    acc = (acc * 31 + s49.b) % 1000003
    acc = (acc * 31 + s49.c) % 1000003
    acc = (acc * 31 + m.x) % 1000003
    acc = (acc * 31 + m18.x) % 1000003
    acc = (acc * 31 + m19.x) % 1000003
    acc = (acc * 31 + m27.x) % 1000003
    acc = (acc * 31 + m30.x) % 1000003
    acc = (acc * 31 + a1[0]) % 1000003
    acc = (acc * 31 + a1[1]) % 1000003
    return acc

fn t1(x int, s S, m M, o ?int) -> int:
    m.x = x
    x = gs.c
    i57 := x
    s.a = x
    i57 = x
    i57 = h4(hm(mkm(9), gs.a), mks(s.b), (o ?else 3), S{a: o.?, b: h2(1, 7), c: ((6 + 0) % 9973)})
    a58 := [4]int{3, hm(mkm(8), 3), 3, 4}
    i59 := hs(s, hm(m, s.b))
    i60 := smalls(mks(gi), s.a)
    _ = bump(&x)
    if i59 % 2 == 0:
        s61 := s
        m62 := gm
    for 0..1 |k63|:
        i60 = gi
        i59 = (x + k63) % 9973
    s64 := hss(s, gs, h4(s.c, S{a: 5, b: 4, c: 7}, a58[i60 % 4], gs))
    s65 := s64
    s66 := hss(mks(gi), mks(s65.a), ((a58[i59 % 4] + a58[i59 % 4]) % 9973))
    i67 := hg(gs.a)
    s68 := s66
    gi = h4(s68.a, S{a: o.?, b: gm.x, c: 6}, gs.b, hss(s64, s, i67))
    x = gs.b
    i69 := s66.b
    m70 := mkm(i69)
    i71 := gm.x
    i72 := i71
    x = gs.b
    i73 := hmm(m, gs, m, gm.x)
    i74 := ((2 + 0) % 9973)
    s68 = mks(gs.a)
    i75 := hmm(m, hss(mks(9), s65, s.a), mkm(i72), i59)
    i76 := s66.b
    i77 := h1(x)
    i76 = ((hs(S{a: 8, b: 8, c: 9}, m70.x) + s68.b) % 9973)
    x = s64.a
    _ = bump(&i67)
    m78 := gm
    s65 = hss(s65, S{a: 8, b: i77, c: s64.a}, i69)
    m79 := gm
    for 0..2 |k80|:
        s81 := gs
        i74 = (smalls(mks(o.?), 6) + k80) % 9973
    s66.c = 3
    m82 := mkm(h1(s68.c))
    if hs(s64, s.a) % 2 == 0:
        _ = bump(&i57)
        if m.x % 2 == 0:
            _ = bump(&i76)
            s83 := mks(h1(1))
            gi = gi
            i84 := ((gi + h4(a58[i73 % 4], s65, i71, gs)) % 9973)
        if 8 % 2 == 0:
            gi = hg(a58[x % 4])
        else:
            gi = smalls(s, h4(hs(S{a: 6, b: 5, c: 6}, 6), s68, i60, gs))
            i85 := hmm(m79, hss(mks(3), gs, i73), gm, gm.x)
            i86 := ((m79.x + ((h4(7, mks(6), 2, s68) + hs(S{a: 5, b: 9, c: 0}, 9)) % 9973)) % 9973)
            gi = ((hmm(m, s, mkm(2), gi) + 7) % 9973)
    else:
        i69 = i76
        i87 := i76
    i71 = h1(o.?)
    i88 := o.?
    m78.x = hg(s64.b)
    s89 := s65
    if h4(s.b, mks(h2(8, 9)), i59, s89) % 2 == 0:
        if i59 % 2 == 0:
            m90 := gm
            gi = s66.a
            gs.a = 3
            i57 = hg(gm.x)
        else:
            a91 := [4]int{h2(8, 6), gi, 3, 4}
            gi = 2
            s92 := s66
        if h4(s68.a, S{a: ((1 + 1) % 9973), b: hmm(mkm(5), s68, m70, 9), c: h1(7)}, i71, hss(mks(9), hss(S{a: 4, b: 3, c: 0}, s65, 9), i60)) % 2 == 0:
            i93 := gm.x
            s65 = mks(gs.c)
            p94 := &i93
            s65 = S{a: i69, b: hg(h4(6, S{a: 4, b: 9, c: 3}, 2, gs)), c: 4}
        else:
            i95 := 2
            m78.x = 0
            _ = bump(&x)
    else:
        for 0..3 |k96|:
            i97 := ((h4(gi, S{a: 8, b: 8, c: 1}, h1(9), hss(s, s68, 0)) + gi) % 9973)
            i57 = (i72 + k96) % 9973
    p98 := &i88
    i99 := h2(i72, 0)
    i75 = i77
    m70.x = i77
    i100 := i73
    s65 = mks(i59)
    i74 = i75
    if 6 % 2 == 0:
        i101 := h4(h1(s66.a), hss(S{a: 3, b: 9, c: 3}, hss(S{a: 7, b: 3, c: 5}, mks(0), 3), i57), smalls(S{a: 5, b: 5, c: 4}, i69), S{a: hs(s68, 5), b: gm.x, c: hmm(m78, gs, gm, 8)})
        s89.b = ((7 + a58[i74 % 4]) % 9973)
    i102 := s66.a
    for 0..3 |k103|:
        if gi % 2 == 0:
            s.a = gi
        else:
            s104 := mks(o.?)
        s64 = hss(S{a: hmm(gm, mks(5), mkm(9), 7), b: 1, c: h2(6, 1)}, S{a: h4(2, s64, 8, s89), b: gm.x, c: 4}, 0)
        s.b = s65.a
        i73 = h1((o ?else 3))
        i105 := h1(hmm(m79, s64, gm, p98.*))
        i73 = (gm.x + k103) % 9973
    i67 = h1(h1(gs.a))
    i59 = h1(i77)
    s106 := hss(mks(h1(6)), S{a: gi, b: gs.c, c: 6}, h2(i99, i72))
    i73 = 4
    i107 := ((i75 + hs(mks(3), gs.a)) % 9973)
    m70.x = h2(hs(gs, 9), 1)
    m82.x = hm(m78, m82.x)
    a108 := [4]int{gi, h4(6, gs, 7, mks(7)), 3, 4}
    p98.* = i76
    i74 = hs(s68, hs(hss(mks(0), mks(7), 6), hm(mkm(1), 0)))
    s64.c = i69
    _ = bump(&i60)
    i109 := 1
    i107 = hs(hss(mks(2), hss(s106, mks(9), 7), m82.x), h1(s89.c))
    i110 := hs(mks(i71), ((h1(6) + gm.x) % 9973))
    acc := 0
    acc = (acc * 31 + x) % 1000003
    acc = (acc * 31 + i57) % 1000003
    acc = (acc * 31 + i59) % 1000003
    acc = (acc * 31 + i60) % 1000003
    acc = (acc * 31 + i67) % 1000003
    acc = (acc * 31 + i69) % 1000003
    acc = (acc * 31 + i71) % 1000003
    acc = (acc * 31 + i72) % 1000003
    acc = (acc * 31 + i73) % 1000003
    acc = (acc * 31 + i74) % 1000003
    acc = (acc * 31 + i75) % 1000003
    acc = (acc * 31 + i76) % 1000003
    acc = (acc * 31 + i77) % 1000003
    acc = (acc * 31 + i99) % 1000003
    acc = (acc * 31 + i100) % 1000003
    acc = (acc * 31 + i102) % 1000003
    acc = (acc * 31 + i107) % 1000003
    acc = (acc * 31 + i109) % 1000003
    acc = (acc * 31 + i110) % 1000003
    acc = (acc * 31 + p98.*) % 1000003
    acc = (acc * 31 + s.a) % 1000003
    acc = (acc * 31 + s.b) % 1000003
    acc = (acc * 31 + s.c) % 1000003
    acc = (acc * 31 + s64.a) % 1000003
    acc = (acc * 31 + s64.b) % 1000003
    acc = (acc * 31 + s64.c) % 1000003
    acc = (acc * 31 + s65.a) % 1000003
    acc = (acc * 31 + s65.b) % 1000003
    acc = (acc * 31 + s65.c) % 1000003
    acc = (acc * 31 + s66.a) % 1000003
    acc = (acc * 31 + s66.b) % 1000003
    acc = (acc * 31 + s66.c) % 1000003
    acc = (acc * 31 + s68.a) % 1000003
    acc = (acc * 31 + s68.b) % 1000003
    acc = (acc * 31 + s68.c) % 1000003
    acc = (acc * 31 + s89.a) % 1000003
    acc = (acc * 31 + s89.b) % 1000003
    acc = (acc * 31 + s89.c) % 1000003
    acc = (acc * 31 + s106.a) % 1000003
    acc = (acc * 31 + s106.b) % 1000003
    acc = (acc * 31 + s106.c) % 1000003
    acc = (acc * 31 + m.x) % 1000003
    acc = (acc * 31 + m70.x) % 1000003
    acc = (acc * 31 + m78.x) % 1000003
    acc = (acc * 31 + m79.x) % 1000003
    acc = (acc * 31 + m82.x) % 1000003
    acc = (acc * 31 + a58[0]) % 1000003
    acc = (acc * 31 + a58[1]) % 1000003
    acc = (acc * 31 + a108[0]) % 1000003
    acc = (acc * 31 + a108[1]) % 1000003
    return acc

fn t2(x int, s S, m M, o ?int) -> int:
    _ = bump(&x)
    i111 := gi
    m112 := gm
    x = 0
    s.a = x
    if x % 2 == 0:
        gi = o.?
    if 7 % 2 == 0:
        if x % 2 == 0:
            i113 := i111
        else:
            s = mks(gi)
            _ = bump(&x)
        s114 := hss(gs, s, gs.a)
        i115 := x
        i116 := s114.c
    else:
        s117 := s
        i118 := h1(2)
        s119 := s117
        i120 := s119.a
    x = gs.a
    x = gi
    i121 := small(x, (((o ?else 3) + i111) % 9973))
    if gi % 2 == 0:
        _ = bump(&x)
        m122 := mkm(h2(x, i111))
    else:
        if s.b % 2 == 0:
            x = ((((((1 + 4) % 9973) + ((6 + 8) % 9973)) % 9973) + i121) % 9973)
        i111 = o.?
    _ = bump(&i121)
    p123 := &i111
    gi = 5
    i124 := 8
    i125 := s.c
    _ = bump(&i121)
    i126 := i124
    s127 := s
    i128 := 9
    m129 := mkm(gm.x)
    i124 = i126
    i130 := ((i128 + gm.x) % 9973)
    i131 := hs(mks(gs.c), gi)
    p123.* = ((((i131 + i121) % 9973) + ((gs.b + p123.*) % 9973)) % 9973)
    m.x = i125
    s127 = gs
    for 0..1 |k132|:
        s.a = smalls(mks(h1(9)), x)
        s133 := hss(mks(i130), hss(s127, mks(9), hm(mkm(3), 2)), 7)
        i134 := s127.b
        i125 = (s133.b + k132) % 9973
    i135 := smalls(s127, smalls(s127, hm(mkm(2), 2)))
    s136 := s
    i137 := 8
    i138 := hmm(m129, mks(((4 + 5) % 9973)), m112, gs.b)
    _ = bump(&i124)
    gi = hg(i137)
    for 0..2 |k139|:
        s127.b = ((m.x + i138) % 9973)
        m140 := m112
        a141 := [4]int{gm.x, i125, 3, 4}
        i121 = (o.? + k139) % 9973
    if i128 % 2 == 0:
        i135 = gi
        i142 := i138
        gs.b = h2(h1(h4(2, mks(5), 9, mks(3))), gs.a)
    else:
        m143 := idm(m112)
        i144 := h4(i124, gs, p123.*, hss(s136, s136, m.x))
        m143.x = ((gi + i125) % 9973)
        for 0..1 |k145|:
            p123.* = i144
            gi = i125
            gi = i135
            m.x = gs.b
            s146 := S{a: hs(S{a: 7, b: 7, c: 5}, p123.*), b: gm.x, c: s.a}
            i135 = (gs.a + k145) % 9973
    i147 := gi
    if 0 % 2 == 0:
        s148 := gs
        p123.* = 9
    if i138 % 2 == 0:
        i121 = i125
    i149 := 2
    i150 := gs.b
    i121 = 8
    m151 := mkm(h1(hs(mks(4), 9)))
    for 0..2 |k152|:
        if gi % 2 == 0:
            s136 = mks(i138)
        else:
            p123.* = i126
            i128 = hm(mkm(o.?), s136.c)
        i150 = 4
        i135 = (hmm(m112, s136, gm, m.x) + k152) % 9973
    i124 = i125
    i121 = i149
    s153 := s
    p123.* = h1(h1(9))
    for 0..2 |k154|:
        if hs(s, hmm(m129, hss(gs, S{a: 3, b: 6, c: 9}, 8), mkm(9), i135)) % 2 == 0:
            i155 := i124
            i156 := h4(s136.a, S{a: h2(8, 9), b: i131, c: s.a}, hs(mks(3), 8), S{a: i149, b: hs(mks(4), 5), c: 4})
        i128 = (h1(small(i138, h1(9))) + k154) % 9973
    i126 = i124
    i157 := ((hs(s153, p123.*) + h2(x, p123.*)) % 9973)
    m.x = h4(m129.x, mks(((2 + 4) % 9973)), hmm(m, mks(8), m129, gi), s)
    i128 = h1(i121)
    i158 := ((gi + ((hmm(mkm(3), mks(9), m129, 3) + hmm(gm, S{a: 9, b: 3, c: 3}, mkm(1), 5)) % 9973)) % 9973)
    s153.c = i125
    i159 := i138
    if i157 % 2 == 0:
        if o.? % 2 == 0:
            p123.* = 7
            i121 = m151.x
        p123.* = i126
        m160 := gm
    else:
        i161 := hg(i125)
        i162 := 2
    s153.b = 7
    m163 := gm
    for 0..3 |k164|:
        for 0..3 |k165|:
            s166 := s
            s153.c = p123.*
            gi = h4(gi, S{a: i137, b: h1(2), c: p123.*}, hmm(m129, s166, m151, hg(3)), mks((o ?else 3)))
            m151.x = 7
            i130 = (hmm(idm(mkm(7)), mks(((3 + 8) % 9973)), idm(mkm(2)), hm(gm, ((8 + 3) % 9973))) + k165) % 9973
        i167 := 0
        p123.* = (o ?else 3)
        i150 = (i150 + k164) % 9973
    _ = bump(&i149)
    m163.x = gm.x
    _ = bump(&i121)
    s.c = 0
    i168 := 1
    gi = i124
    m169 := m112
    _ = bump(&i158)
    i121 = m.x
    s153 = s
    acc := 0
    acc = (acc * 31 + x) % 1000003
    acc = (acc * 31 + i121) % 1000003
    acc = (acc * 31 + i124) % 1000003
    acc = (acc * 31 + i125) % 1000003
    acc = (acc * 31 + i126) % 1000003
    acc = (acc * 31 + i128) % 1000003
    acc = (acc * 31 + i130) % 1000003
    acc = (acc * 31 + i131) % 1000003
    acc = (acc * 31 + i135) % 1000003
    acc = (acc * 31 + i137) % 1000003
    acc = (acc * 31 + i138) % 1000003
    acc = (acc * 31 + i147) % 1000003
    acc = (acc * 31 + i149) % 1000003
    acc = (acc * 31 + i150) % 1000003
    acc = (acc * 31 + i157) % 1000003
    acc = (acc * 31 + i158) % 1000003
    acc = (acc * 31 + i159) % 1000003
    acc = (acc * 31 + i168) % 1000003
    acc = (acc * 31 + p123.*) % 1000003
    acc = (acc * 31 + s.a) % 1000003
    acc = (acc * 31 + s.b) % 1000003
    acc = (acc * 31 + s.c) % 1000003
    acc = (acc * 31 + s127.a) % 1000003
    acc = (acc * 31 + s127.b) % 1000003
    acc = (acc * 31 + s127.c) % 1000003
    acc = (acc * 31 + s136.a) % 1000003
    acc = (acc * 31 + s136.b) % 1000003
    acc = (acc * 31 + s136.c) % 1000003
    acc = (acc * 31 + s153.a) % 1000003
    acc = (acc * 31 + s153.b) % 1000003
    acc = (acc * 31 + s153.c) % 1000003
    acc = (acc * 31 + m.x) % 1000003
    acc = (acc * 31 + m112.x) % 1000003
    acc = (acc * 31 + m129.x) % 1000003
    acc = (acc * 31 + m151.x) % 1000003
    acc = (acc * 31 + m163.x) % 1000003
    acc = (acc * 31 + m169.x) % 1000003
    return acc

test.eq(t0(6, mks(1), mkm(3), 9), 159485)
test.eq(gi, 0)
test.eq(t1(4, mks(2), mkm(0), 2), 408383)
test.eq(gi, 5257)
test.eq(t2(0, mks(1), mkm(2), 0), 296885)
test.eq(gi, 10)
--cytest: pass
