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
    i1 := s.c
    p2 := &x
    i1 = i1
    i1 = p2.*
    s.b = gi
    i3 := 6
    i4 := 2
    i5 := m.x
    p6 := &i1
    p7 := &i4
    s.c = (o ?else 3)
    for 0..2 |k8|:
        i5 = gm.x
        for 0..1 |k9|:
            p2.* = i3
            s10 := s
            i11 := 9
            s10.a = hm(mkm(i11), i5)
            i5 = (h2(i5, hm(m, ((5 + 5) % 9973))) + k9) % 9973
        i5 = (h1(gi) + k8) % 9973
    i12 := hs(hss(mks(1), S{a: 4, b: 7, c: 1}, h4(0, s, 4, mks(6))), i3)
    s13 := mks(h2(hmm(m, mks(4), gm, 9), i12))
    for 0..1 |k14|:
        gs.c = 3
        for 0..1 |k15|:
            s16 := gs
            gi = i12
            i17 := p2.*
            gi = gs.c
            p18 := &i17
            i12 = (s16.a + k15) % 9973
        i3 = (h2(hg(gi), s13.b) + k14) % 9973
    i19 := s.b
    i20 := gm.x
    i21 := o.?
    for 0..1 |k22|:
        i23 := gm.x
        _ = bump(&i23)
        i3 = (i5 + k22) % 9973
    for 0..1 |k24|:
        a25 := [4]int{gs.b, h4(3, s, 7, mks(8)), 3, 4}
        i26 := i21
        for 0..1 |k27|:
            p6.* = i26
            i21 = (2 + k27) % 9973
        s13.a = hs(hss(hss(mks(6), mks(1), 5), S{a: 2, b: 6, c: 4}, (o ?else 3)), (o ?else 3))
        i19 = s.a
        i21 = ((o ?else 3) + k24) % 9973
    if i5 % 2 == 0:
        i28 := h4(hg(s13.b), mks(p7.*), ((hmm(m, mks(4), m, 0) + gs.c) % 9973), gs)
        i29 := 6
        _ = bump(&i5)
        p2.* = 1
    else:
        for 0..3 |k30|:
            i31 := m.x
            i5 = (((m.x + i20) % 9973) + k30) % 9973
        if i20 % 2 == 0:
            i32 := h1(i20)
            i32 = h2(p2.*, hs(hss(mks(0), mks(9), 8), smalls(mks(3), 9)))
        else:
            i33 := gi
            m34 := idm(m)
            s13 = mks(hs(s13, hmm(m, s13, m, 7)))
        i20 = gi
    m35 := m
    for 0..1 |k36|:
        m35.x = i19
        s37 := S{a: hmm(m35, mks(3), m35, 2), b: s.b, c: ((i20 + i12) % 9973)}
        i38 := o.?
        i3 = i19
        i3 = h4(o.?, hss(s13, S{a: 0, b: 8, c: 4}, smalls(gs, 1)), gi, mks(p7.*))
        i21 = (o.? + k36) % 9973
    for 0..3 |k39|:
        s40 := S{a: 0, b: s.b, c: o.?}
        for 0..2 |k41|:
            i5 = m.x
            p6.* = i19
            i21 = (hm(m35, s13.c) + k41) % 9973
        for 0..2 |k42|:
            s = mks(5)
            i43 := p6.*
            p7.* = 1
            i5 = (h1(m35.x) + k42) % 9973
        s44 := gs
        i3 = (((h1(o.?) + gm.x) % 9973) + k39) % 9973
    i45 := h1(i3)
    m35.x = smalls(gs, i3)
    i5 = i3
    s13.c = 3
    s13 = s
    s.b = s13.a
    i45 = o.?
    s13 = s13
    p46 := &i19
    if h4(s.c, hss(S{a: 2, b: 0, c: 1}, mks(2), ((0 + 7) % 9973)), i3, hss(mks(2), S{a: 8, b: 5, c: 1}, i20)) % 2 == 0:
        i47 := gm.x
        i48 := i21
        m49 := m35
        m50 := gm
    else:
        for 0..2 |k51|:
            s = gs
            m52 := mkm(gi)
            i12 = (((gm.x + s13.a) % 9973) + k51) % 9973
    a53 := [4]int{p6.*, i21, 3, 4}
    m35.x = gi
    i54 := s13.c
    s55 := s
    i56 := h2(s.b, s.a)
    s55 = mks(6)
    p2.* = hmm(m, s13, idm(mkm(3)), i20)
    p46.* = 8
    for 0..2 |k57|:
        i58 := p6.*
        gi = a53[i56 % 4]
        s59 := hss(mks(a53[i20 % 4]), S{a: 0, b: p7.*, c: hs(s, 0)}, gm.x)
        i12 = (gs.c + k57) % 9973
    i21 = s.a
    s60 := mks((o ?else 3))
    i61 := hs(hss(s, mks(0), m35.x), i21)
    p2.* = i54
    i62 := i54
    i63 := gi
    s13 = hss(gs, S{a: ((5 + 8) % 9973), b: h4(9, mks(0), 9, mks(8)), c: hs(S{a: 7, b: 7, c: 2}, 2)}, h2(h2(1, 7), i45))
    i20 = 9
    m.x = s55.c
    p46.* = i21
    gi = p46.*
    m.x = 3
    i5 = p46.*
    i63 = o.?
    i64 := smalls(s13, a53[i56 % 4])
    p2.* = i56
    s65 := s13
    for 0..3 |k66|:
        s67 := S{a: i20, b: i62, c: ((3 + o.?) % 9973)}
        i68 := hmm(m35, hss(s, S{a: 0, b: 6, c: 0}, 5), m35, gi)
        _ = bump(&i62)
        i12 = (6 + k66) % 9973
    if h1(o.?) % 2 == 0:
        s55.a = hs(s65, hmm(mkm(6), s, m, i64))
        a69 := [4]int{gi, 3, 3, 4}
    else:
        i70 := i63
        m71 := m35
    m.x = i5
    a72 := [4]int{small(6, 3), i20, 3, 4}
    m35.x = i54
    if hm(m, m35.x) % 2 == 0:
        s55.a = hs(s65, m.x)
        s60.c = h4(o.?, gs, i45, gs)
    s73 := gs
    p2.* = gs.a
    i74 := hg(0)
    m.x = h1(i64)
    acc := 0
    acc = (acc * 31 + i3) % 1000003
    acc = (acc * 31 + i5) % 1000003
    acc = (acc * 31 + i12) % 1000003
    acc = (acc * 31 + i20) % 1000003
    acc = (acc * 31 + i21) % 1000003
    acc = (acc * 31 + i45) % 1000003
    acc = (acc * 31 + i54) % 1000003
    acc = (acc * 31 + i56) % 1000003
    acc = (acc * 31 + i61) % 1000003
    acc = (acc * 31 + i62) % 1000003
    acc = (acc * 31 + i63) % 1000003
    acc = (acc * 31 + i64) % 1000003
    acc = (acc * 31 + i74) % 1000003
    acc = (acc * 31 + p2.*) % 1000003
    acc = (acc * 31 + p6.*) % 1000003
    acc = (acc * 31 + p7.*) % 1000003
    acc = (acc * 31 + p46.*) % 1000003
    acc = (acc * 31 + s.a) % 1000003
    acc = (acc * 31 + s.b) % 1000003
    acc = (acc * 31 + s.c) % 1000003
    acc = (acc * 31 + s13.a) % 1000003
    acc = (acc * 31 + s13.b) % 1000003
    acc = (acc * 31 + s13.c) % 1000003
    acc = (acc * 31 + s55.a) % 1000003
    acc = (acc * 31 + s55.b) % 1000003
    acc = (acc * 31 + s55.c) % 1000003
    acc = (acc * 31 + s60.a) % 1000003
    acc = (acc * 31 + s60.b) % 1000003
    acc = (acc * 31 + s60.c) % 1000003
    acc = (acc * 31 + s65.a) % 1000003
    acc = (acc * 31 + s65.b) % 1000003
    acc = (acc * 31 + s65.c) % 1000003
    acc = (acc * 31 + s73.a) % 1000003
    acc = (acc * 31 + s73.b) % 1000003
    acc = (acc * 31 + s73.c) % 1000003
    acc = (acc * 31 + m.x) % 1000003
    acc = (acc * 31 + m35.x) % 1000003
    acc = (acc * 31 + a53[0]) % 1000003
    acc = (acc * 31 + a53[1]) % 1000003
    acc = (acc * 31 + a72[0]) % 1000003
    acc = (acc * 31 + a72[1]) % 1000003
    return acc

fn t1(x int, s S, m M, o ?int) -> int:
    i75 := 3
    for 0..3 |k76|:
        i75 = i75
        i75 = h1(o.?)
        x = (gm.x + k76) % 9973
    gs.c = (o ?else 3)
    i77 := s.c
    s.a = 4
    gi = gm.x
    _ = bump(&x)
    m78 := idm(m)
    a79 := [4]int{hs(s, 3), h4(4, mks(0), 5, gs), 3, 4}
    if i75 % 2 == 0:
        i75 = x
        _ = bump(&i75)
        _ = bump(&i77)
        m80 := mkm(h1(0))
    s.a = o.?
    i81 := 4
    p82 := &i81
    m83 := m
    a84 := [4]int{((1 + 1) % 9973), 8, 3, 4}
    m83.x = s.b
    i85 := x
    i85 = gs.c
    i75 = 4
    for 0..3 |k86|:
        i87 := gs.b
        m88 := mkm(h4(p82.*, hss(s, mks(2), 1), ((8 + 1) % 9973), hss(s, s, 4)))
        m.x = m78.x
        s.c = 4
        i77 = (i85 + k86) % 9973
    s.a = i77
    p89 := &x
    i90 := 6
    if i77 % 2 == 0:
        for 0..2 |k91|:
            i92 := (o ?else 3)
            s93 := mks(a84[i90 % 4])
            i85 = ((p82.* + p89.*) % 9973)
            s94 := gs
            i77 = (i75 + k91) % 9973
        a95 := [4]int{p89.*, s.c, 3, 4}
        i96 := 4
        for 0..1 |k97|:
            m98 := gm
            i90 = (s.b + k97) % 9973
    s = mks(i85)
    i99 := hm(idm(m78), i90)
    m83.x = m83.x
    s.b = i75
    p100 := &i75
    i101 := i99
    m78.x = s.c
    a102 := [4]int{6, i77, 3, 4}
    i77 = gm.x
    s103 := s
    p104 := &i77
    i90 = i101
    s.c = h2(o.?, hs(s, gm.x))
    for 0..1 |k105|:
        m106 := mkm(gi)
        i101 = (6 + k105) % 9973
    p82.* = h4(hm(mkm(4), i85), s103, 6, mks(gm.x))
    m107 := m
    _ = bump(&i101)
    if 4 % 2 == 0:
        s103 = mks(h1(gm.x))
        i101 = gi
    else:
        p82.* = gm.x
        p100.* = p104.*
        m108 := mkm(gs.a)
        _ = bump(&i99)
    s103.a = m83.x
    s103 = mks((o ?else 3))
    for 0..1 |k109|:
        gs.b = i99
        s = hss(s103, hss(hss(s103, mks(5), 4), hss(S{a: 4, b: 3, c: 6}, S{a: 1, b: 3, c: 3}, 5), m83.x), h4(((3 + 5) % 9973), mks(8), h2(1, 9), s103))
        if 1 % 2 == 0:
            gi = gs.b
            s110 := hss(hss(mks(7), S{a: 5, b: 1, c: 6}, small(9, 1)), s, gs.b)
        else:
            p100.* = h2(hg(o.?), o.?)
        i85 = (7 + k109) % 9973
    m111 := mkm(gi)
    s = mks(0)
    m111.x = 2
    _ = bump(&i101)
    s103.b = hmm(m107, s, idm(m111), h4(small(6, 1), hss(mks(8), mks(3), 0), hs(s, 6), s103))
    i112 := s103.c
    s113 := S{a: i85, b: i99, c: m111.x}
    s113.a = i112
    i99 = s103.b
    s114 := hss(gs, hss(mks(5), S{a: 5, b: 1, c: 0}, 8), gm.x)
    if hs(mks(p100.*), hg(m107.x)) % 2 == 0:
        s103 = mks(m111.x)
        _ = bump(&i99)
        i115 := 7
    else:
        i112 = ((o.? + hs(S{a: 2, b: 6, c: 2}, i112)) % 9973)
        p100.* = i101
        i85 = gi
    m78.x = smalls(hss(hss(mks(2), S{a: 5, b: 5, c: 4}, 8), s114, gi), s.c)
    m111.x = (o ?else 3)
    i85 = o.?
    p116 := &i99
    s117 := mks(gi)
    p118 := &i85
    i90 = s103.b
    if i101 % 2 == 0:
        i101 = i101
    else:
        for 0..3 |k119|:
            gi = ((h4(m111.x, s103, o.?, hss(s113, mks(8), 1)) + i90) % 9973)
            i101 = (s117.b + k119) % 9973
    m120 := idm(idm(mkm(4)))
    i121 := gs.c
    i122 := m.x
    for 0..2 |k123|:
        for 0..2 |k124|:
            m.x = gm.x
            i121 = m120.x
            m125 := mkm(s113.c)
            i101 = (s114.b + k124) % 9973
        i112 = (2 + k123) % 9973
    p126 := &i122
    i127 := m107.x
    acc := 0
    acc = (acc * 31 + i90) % 1000003
    acc = (acc * 31 + i101) % 1000003
    acc = (acc * 31 + i112) % 1000003
    acc = (acc * 31 + i121) % 1000003
    acc = (acc * 31 + i127) % 1000003
    acc = (acc * 31 + p82.*) % 1000003
    acc = (acc * 31 + p89.*) % 1000003
    acc = (acc * 31 + p100.*) % 1000003
    acc = (acc * 31 + p104.*) % 1000003
    acc = (acc * 31 + p116.*) % 1000003
    acc = (acc * 31 + p118.*) % 1000003
    acc = (acc * 31 + p126.*) % 1000003
    acc = (acc * 31 + s.a) % 1000003
    acc = (acc * 31 + s.b) % 1000003
    acc = (acc * 31 + s.c) % 1000003
    acc = (acc * 31 + s103.a) % 1000003
    acc = (acc * 31 + s103.b) % 1000003
    acc = (acc * 31 + s103.c) % 1000003
    acc = (acc * 31 + s113.a) % 1000003
    acc = (acc * 31 + s113.b) % 1000003
    acc = (acc * 31 + s113.c) % 1000003
    acc = (acc * 31 + s114.a) % 1000003
    acc = (acc * 31 + s114.b) % 1000003
    acc = (acc * 31 + s114.c) % 1000003
    acc = (acc * 31 + s117.a) % 1000003
    acc = (acc * 31 + s117.b) % 1000003
    acc = (acc * 31 + s117.c) % 1000003
    acc = (acc * 31 + m.x) % 1000003
    acc = (acc * 31 + m78.x) % 1000003
    acc = (acc * 31 + m83.x) % 1000003
    acc = (acc * 31 + m107.x) % 1000003
    acc = (acc * 31 + m111.x) % 1000003
    acc = (acc * 31 + m120.x) % 1000003
    acc = (acc * 31 + a79[0]) % 1000003
    acc = (acc * 31 + a79[1]) % 1000003
    acc = (acc * 31 + a84[0]) % 1000003
    acc = (acc * 31 + a84[1]) % 1000003
    acc = (acc * 31 + a102[0]) % 1000003
    acc = (acc * 31 + a102[1]) % 1000003
    return acc

fn t2(x int, s S, m M, o ?int) -> int:
    i128 := o.?
    s = s
    s129 := mks(4)
    _ = bump(&x)
    if gm.x % 2 == 0:
        if h1(hm(m, i128)) % 2 == 0:
            gi = 7
            i130 := smalls(S{a: h2(7, 3), b: gi, c: s129.b}, ((i128 + s.b) % 9973))
        for 0..3 |k131|:
            i132 := ((h4(((6 + 8) % 9973), s129, i128, s) + s129.a) % 9973)
            m.x = s.c
            i128 = (0 + k131) % 9973
        s129.a = s.b
    else:
        i133 := hmm(gm, s129, gm, s129.c)
        i134 := s.a
        s135 := mks(gs.b)
        s135 = s
    s129.c = s129.a
    _ = bump(&i128)
    i136 := i128
    x = 2
    i137 := gs.b
    x = smalls(s129, 2)
    i138 := x
    i136 = x
    p139 := &i138
    _ = bump(&x)
    p140 := &i128
    i141 := o.?
    m.x = m.x
    p142 := &i141
    i143 := ((h2(h4(7, s, 2, gs), x) + gs.b) % 9973)
    i144 := hg(i137)
    i145 := x
    i145 = i136
    i146 := h2(i145, hg(hs(S{a: 8, b: 3, c: 2}, 0)))
    s147 := gs
    s147 = s129
    for 0..1 |k148|:
        s147.a = ((smalls(s129, (o ?else 3)) + 7) % 9973)
        s149 := hss(s147, s, hmm(mkm(9), s, gm, o.?))
        p139.* = s129.a
        i150 := i143
        i151 := gm.x
        i145 = (4 + k148) % 9973
    m.x = gm.x
    i136 = ((gm.x + gi) % 9973)
    m.x = p140.*
    p142.* = i143
    i152 := h1(gi)
    if o.? % 2 == 0:
        if 5 % 2 == 0:
            gi = hg(i137)
            i153 := 2
            i144 = o.?
        else:
            i144 = i144
    else:
        i154 := ((gi + p139.*) % 9973)
        p155 := &i154
        i144 = smalls(S{a: h1(8), b: (o ?else 3), c: i144}, i143)
    m156 := m
    i157 := i136
    for 0..1 |k158|:
        x = (o ?else 3)
        s129.c = smalls(mks(gm.x), ((h1(6) + hs(S{a: 2, b: 2, c: 5}, 1)) % 9973))
        i137 = (i157 + k158) % 9973
    i159 := ((hs(s, i144) + i143) % 9973)
    m156.x = 8
    if s147.b % 2 == 0:
        i160 := h1(i137)
        i160 = smalls(s147, i145)
        i161 := ((gi + 7) % 9973)
    else:
        i157 = hm(mkm(6), h4(x, s129, h4(5, mks(5), 5, mks(5)), mks(7)))
        if gm.x % 2 == 0:
            gi = i152
        m.x = 7
        i162 := hg(i136)
    i146 = ((0 + gi) % 9973)
    if 6 % 2 == 0:
        i157 = h4(6, hss(s, S{a: 6, b: 3, c: 4}, h4(6, S{a: 8, b: 7, c: 2}, 1, s147)), h2(m156.x, 3), gs)
        if i159 % 2 == 0:
            s129.c = 8
            s163 := mks((o ?else 3))
    else:
        if h1(((h1(4) + s.b) % 9973)) % 2 == 0:
            p142.* = 1
            gi = gi
            i164 := hm(m156, i157)
            i165 := i144
        s147.b = hs(hss(mks(2), s147, 4), gi)
        s166 := mks(i146)
        i145 = hmm(idm(gm), S{a: i146, b: (o ?else 3), c: 4}, mkm(h4(2, mks(8), 5, gs)), i144)
    i137 = p142.*
    for 0..1 |k167|:
        s129.c = hg(smalls(mks(4), m156.x))
        _ = bump(&i145)
        i168 := gs.b
        m169 := m156
        i170 := 8
        i144 = (gm.x + k167) % 9973
    s171 := S{a: ((8 + gm.x) % 9973), b: 7, c: i159}
    for 0..1 |k172|:
        m156.x = 7
        s173 := s171
        i137 = (s.c + k172) % 9973
    s174 := mks(i152)
    i175 := small(hmm(m156, s, gm, hm(mkm(5), 4)), i137)
    i176 := i152
    gi = i176
    gs.b = h1(s171.b)
    i177 := 1
    m156.x = s129.b
    m178 := m
    i179 := 7
    m180 := idm(m178)
    m181 := m180
    i159 = h2(gm.x, h2(8, small(0, 3)))
    m182 := idm(idm(mkm(8)))
    i183 := gi
    s184 := mks(gs.c)
    s129 = mks(i137)
    _ = bump(&i179)
    p185 := &i176
    i186 := i144
    s187 := S{a: ((s184.b + ((4 + 4) % 9973)) % 9973), b: i177, c: s171.b}
    i188 := p140.*
    a189 := [4]int{i144, hm(mkm(5), 6), 3, 4}
    i159 = gs.b
    x = 3
    i190 := i188
    acc := 0
    acc = (acc * 31 + x) % 1000003
    acc = (acc * 31 + i136) % 1000003
    acc = (acc * 31 + i137) % 1000003
    acc = (acc * 31 + i143) % 1000003
    acc = (acc * 31 + i144) % 1000003
    acc = (acc * 31 + i145) % 1000003
    acc = (acc * 31 + i146) % 1000003
    acc = (acc * 31 + i152) % 1000003
    acc = (acc * 31 + i157) % 1000003
    acc = (acc * 31 + i159) % 1000003
    acc = (acc * 31 + i175) % 1000003
    acc = (acc * 31 + i177) % 1000003
    acc = (acc * 31 + i179) % 1000003
    acc = (acc * 31 + i183) % 1000003
    acc = (acc * 31 + i186) % 1000003
    acc = (acc * 31 + i188) % 1000003
    acc = (acc * 31 + i190) % 1000003
    acc = (acc * 31 + p139.*) % 1000003
    acc = (acc * 31 + p140.*) % 1000003
    acc = (acc * 31 + p142.*) % 1000003
    acc = (acc * 31 + p185.*) % 1000003
    acc = (acc * 31 + s.a) % 1000003
    acc = (acc * 31 + s.b) % 1000003
    acc = (acc * 31 + s.c) % 1000003
    acc = (acc * 31 + s129.a) % 1000003
    acc = (acc * 31 + s129.b) % 1000003
    acc = (acc * 31 + s129.c) % 1000003
    acc = (acc * 31 + s147.a) % 1000003
    acc = (acc * 31 + s147.b) % 1000003
    acc = (acc * 31 + s147.c) % 1000003
    acc = (acc * 31 + s171.a) % 1000003
    acc = (acc * 31 + s171.b) % 1000003
    acc = (acc * 31 + s171.c) % 1000003
    acc = (acc * 31 + s174.a) % 1000003
    acc = (acc * 31 + s174.b) % 1000003
    acc = (acc * 31 + s174.c) % 1000003
    acc = (acc * 31 + s184.a) % 1000003
    acc = (acc * 31 + s184.b) % 1000003
    acc = (acc * 31 + s184.c) % 1000003
    acc = (acc * 31 + s187.a) % 1000003
    acc = (acc * 31 + s187.b) % 1000003
    acc = (acc * 31 + s187.c) % 1000003
    acc = (acc * 31 + m.x) % 1000003
    acc = (acc * 31 + m156.x) % 1000003
    acc = (acc * 31 + m178.x) % 1000003
    acc = (acc * 31 + m180.x) % 1000003
    acc = (acc * 31 + m181.x) % 1000003
    acc = (acc * 31 + m182.x) % 1000003
    acc = (acc * 31 + a189[0]) % 1000003
    acc = (acc * 31 + a189[1]) % 1000003
    return acc

test.eq(t0(2, mks(1), mkm(1), 6), 455170)
test.eq(gi, 7)
test.eq(t1(6, mks(3), mkm(9), 6), 779928)
test.eq(gi, 297)
test.eq(t2(0, mks(0), mkm(8), 7), 558806)
test.eq(gi, 3840)
--cytest: pass
