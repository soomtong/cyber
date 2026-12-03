-- Matrix algebra over any number type: a `Matrix[T]` adds, multiplies and transposes, and finds the determinant,
-- the inverse and the solution of a linear system by Gauss-Jordan elimination. With `float` the results round;
-- with `Frac`, a fraction of two integers, they are exact:
--   cyber examples/matrix.cy
--   cyber examples/matrix.cy '2 1 -1; -3 -1 2; -2 1 2' '8 -11 -3'
-- A matrix is rows split by `;`, a vector numbers split by spaces.
use math
use os

-- A fraction in lowest terms with a positive denominator.
type Frac:
    with Display
    num int
    den int

fn gcd(a int, b int) -> int:
    return if (b == 0) math.abs(a) else gcd(b, a % b)

fn Frac :: @init(n int) -> Frac:
    return {num=n, den=1}

fn Frac :: of(num int, den int) -> Frac:
    if den == 0:
        panic('A fraction with the denominator 0.')
    g := gcd(num, den)
    sign := if (den < 0) -1 else 1
    return {num=sign * num / g, den=sign * den / g}

fn (&Frac) `+`(o Frac) -> Frac:
    return Frac.of(self.num * o.den + o.num * self.den, self.den * o.den)

fn (&Frac) `-`(o Frac) -> Frac:
    return Frac.of(self.num * o.den - o.num * self.den, self.den * o.den)

fn (&Frac) `-`() -> Frac:
    return {num=-self.num, den=self.den}

fn (&Frac) `*`(o Frac) -> Frac:
    return Frac.of(self.num * o.num, self.den * o.den)

fn (&Frac) `/`(o Frac) -> Frac:
    return Frac.of(self.num * o.den, self.den * o.num)

fn (&Frac) text() -> str:
    return if (self.den == 1) '%{self.num}' else '%{self.num}/%{self.den}'

-- A matrix of `rows` x `cols` numbers, row by row.
type Matrix[T Any]:
    rows int
    cols int
    data []T

fn Matrix[] :: zero(rows int, cols int) -> Self:
    return {rows=rows, cols=cols, data=[]T(rows * cols, T(0))}

fn Matrix[] :: identity(n int) -> Self:
    m := Self.zero(n, n)
    for 0..n |i|:
        m[i, i] = T(1)
    return m

-- `m[r, c]` reads the number at row `r` and column `c`, `m[r, c] = v` writes it.
fn (&Matrix[]) @index(r int, c int) -> T:
    return self.data[r * self.cols + c]

fn (&&Matrix[]) @set_index(r int, c int, v T):
    self.data[r * self.cols + c] = v

fn (&Matrix[]) `+`(o &Self) -> Self:
    if self.rows != o.rows or self.cols != o.cols:
        panic('Adding a %{self.rows}x%{self.cols} matrix and a %{o.rows}x%{o.cols} one.')
    res := Self.zero(self.rows, self.cols)
    for 0..self.data.len() |i|:
        res.data[i] = self.data[i] + o.data[i]
    return res

fn (&Matrix[]) `*`(o &Self) -> Self:
    if self.cols != o.rows:
        panic('Multiplying a %{self.rows}x%{self.cols} matrix by a %{o.rows}x%{o.cols} one.')
    res := Self.zero(self.rows, o.cols)
    for 0..self.rows |r|:
        for 0..o.cols |c|:
            sum := T(0)
            for 0..self.cols |k|:
                sum += self[r, k] * o[k, c]
            res[r, c] = sum
    return res

fn (&Matrix[]) transpose() -> Self:
    res := Self.zero(self.cols, self.rows)
    for 0..self.rows |r|:
        for 0..self.cols |c|:
            res[c, r] = self[r, c]
    return res

fn (&&Matrix[]) swap_rows(a int, b int):
    for 0..self.cols |c|:
        t := self[a, c]
        self[a, c] = self[b, c]
        self[b, c] = t

-- A copy with its own numbers. A copy of the struct (`self.*`) would share `data`, as a copy of a slice does.
fn (&Matrix[]) copy() -> Self:
    return {rows=self.rows, cols=self.cols, data=self.data.clone()}

-- Reduces `[self | rhs]` to `[I | x]` by Gauss-Jordan elimination, row operations on both. Returns the determinant
-- of `self`, 0 when it is singular (then `rhs` is left part way).
fn (&Matrix[]) eliminate(rhs &&Self) -> T:
    m := self.copy()
    det := T(1)
    for 0..m.rows |col|:
        pivot := col
        while pivot < m.rows and m[pivot, col] == T(0):
            pivot += 1
        if pivot == m.rows:
            return T(0)
        if pivot != col:
            m.swap_rows(pivot, col)
            rhs.swap_rows(pivot, col)
            det = -det
        p := m[col, col]
        det = det * p
        for 0..m.cols |c|:
            m[col, c] /= p
        for 0..rhs.cols |c|:
            rhs[col, c] /= p
        for 0..m.rows |r|:
            if r == col:
                continue
            f := m[r, col]
            if f == T(0):
                continue
            for 0..m.cols |c|:
                m[r, c] -= f * m[col, c]
            for 0..rhs.cols |c|:
                rhs[r, c] -= f * rhs[col, c]
    return det

fn (&Matrix[]) det() -> T:
    rhs := Self.zero(self.rows, 0)
    return self.eliminate(&&rhs)

fn (&Matrix[]) inverse() -> ?Self:
    inv := Self.identity(self.rows)
    if self.eliminate(&&inv) == T(0):
        return none
    return inv

fn (&Matrix[]) text() -> str:
    cells := []str{}
    width := 0
    for self.data |v|:
        cells += str(v)
        width = max(width, cells.last().count())
    lines := []str{}
    for 0..self.rows |r|:
        row := []str{}
        for 0..self.cols |c|:
            row += cells[r * self.cols + c].pad_left(width)
        lines += '  [%{row.join('  ')}]'
    return lines.join('\n')

fn parse_matrix(text str) -> ?Matrix[Frac]:
    rows := [][]Frac{}
    for text.split(';') |line|:
        row := []Frac{}
        for line.split() |w|:
            row += parse_frac(w) ?else return none
        rows += row
    if rows.len() == 0 or rows[0].len() == 0:
        return none
    m := Matrix[Frac].zero(rows.len(), rows[0].len())
    for 0..rows.len() |r|:
        if rows[r].len() != m.cols:
            return none
        for 0..m.cols |c|:
            m[r, c] = rows[r][c]
    return m

fn parse_frac(w str) -> ?Frac:
    parts := w.split('/')
    num := int.parse(parts[0]) !else return none
    if parts.len() == 1:
        return Frac(num)
    den := int.parse(parts[1]) !else return none
    return if (den == 0 or parts.len() > 2) none else Frac.of(num, den)

fn report(a &Matrix[%T], b &Matrix[T]):
    print('A =\n%{a.text()}')
    print('det A = %{a.det()}')
    print('A^T =\n%{a.transpose().text()}')
    print('A * A =\n%{(a * a).text()}')
    if a.inverse() |inv|:
        print('A^-1 =\n%{inv.text()}')
        print('A * A^-1 =\n%{(a * inv).text()}')
        print('x = A^-1 b =\n%{(inv * b).text()}')
    else:
        print('A has no inverse.')

fn main():
    args := os.args()[1..]
    a := parse_matrix(if (args.len() > 0) args[0] else '2 1 -1; -3 -1 2; -2 1 2') ?else:
        eprint('A matrix is rows of numbers split by `;`, all of the same length: `1 2; 3 4`.')
        os.exit(1)
    b_text := if (args.len() > 1) args[1] else '8 -11 -3'
    b := parse_matrix(b_text.split().join(';')) ?else:
        eprint('A vector is numbers split by spaces.')
        os.exit(1)
    report(&a, &b)
    fa := Matrix[float].zero(a.rows, a.cols)
    for 0..a.data.len() |i|:
        fa.data[i] = float(a.data[i].num) / float(a.data[i].den)
    if fa.inverse() |inv|:
        print('\nIn float, A^-1 =\n%{inv.text()}')
