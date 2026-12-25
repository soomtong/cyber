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

fn Frac::@init(n int) -> Frac:
    return {num: n, den: 1}

fn Frac::of(num int, den int) -> Frac:
    if den == 0:
        panic('A fraction with the denominator 0.')
    g := gcd(num, den)
    sign := if (den < 0) -1 else 1
    return {num: sign * num / g, den: sign * den / g}

fn (&Frac) `+`(o Frac) -> Frac:
    return Frac.of(self.num * o.den + o.num * self.den, self.den * o.den)

fn (&Frac) `-`(o Frac) -> Frac:
    return Frac.of(self.num * o.den - o.num * self.den, self.den * o.den)

fn (&Frac) `-`() -> Frac:
    return {num: -self.num, den: self.den}

fn (&Frac) `*`(o Frac) -> Frac:
    return Frac.of(self.num * o.num, self.den * o.den)

fn (&Frac) `/`(o Frac) -> Frac:
    return Frac.of(self.num * o.den, self.den * o.num)

fn (&Frac) text() -> str:
    return if (self.den == 1) '%{self.num}' else '%{self.num}/%{self.den}'

fn (&Frac) to_float() -> float:
    return float(self.num) / float(self.den)

-- The fraction in `w`, such as `3` or `-2/4`, or `none` when it is not one.
fn Frac::parse(w str) -> ?Frac:
    parts := w.split('/')
    num := int.parse(parts[0]) !else return none
    den := 1
    if parts.len() == 2:
        den = int.parse(parts[1]) !else return none
    return if (den == 0 or parts.len() > 2) none else Frac.of(num, den)

-- A matrix of `rows` x `cols` numbers, row by row.
type Matrix[T Any]:
    with Display
    rows int
    cols int
    data []T

fn Matrix[]::zero(rows int, cols int) -> Self:
    return {rows: rows, cols: cols, data: []T(rows * cols, T(0))}

fn Matrix[]::identity(n int) -> Self:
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
        self[a, c], self[b, c] = self[b, c], self[a, c]

-- A copy with its own numbers. A copy of the struct (`self.*`) would share `data`, as a copy of a slice does.
fn (&Matrix[]) copy() -> Self:
    return {rows: self.rows, cols: self.cols, data: self.data.clone()}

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
        det *= p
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

-- A matrix of the same shape with `f` of each number.
fn (&Matrix[]) map(f fn(T) -> %U) -> Matrix[U]:
    data := []U{}
    for self.data |v|:
        data += f(v)
    return {rows: self.rows, cols: self.cols, data: data}

-- The rows in brackets, the numbers right-aligned in columns of one width.
fn (&Matrix[]) text() -> str:
    width := 0
    for self.data |v|:
        width = max(width, str(v).count())
    lines := []str{}
    for 0..self.rows |r|:
        row := []str{}
        for 0..self.cols |c|:
            row += str(self[r, c]).pad_left(width)
        lines += '  [%{row.join('  ')}]'
    return lines.join('\n')

-- Numbers split by spaces: `2 1 -1/2`.
fn parse_row(text str) -> ?[]Frac:
    row := []Frac{}
    for text.split() |w|:
        row += Frac.parse(w) ?else return none
    return row

-- Rows split by `;`, all of the same length: `2 1; -1 1/2`.
fn parse_matrix(text str) -> ?Matrix[Frac]:
    m := Matrix[Frac]{rows: 0, cols: 0, data: {}}
    for text.split(';') |line|:
        row := parse_row(line) ?else return none
        if m.rows == 0:
            m.cols = row.len()
        if row.len() != m.cols or m.cols == 0:
            return none
        m.rows += 1
        m.data += row
    return m

-- A column of the numbers of a row: `8 -11 -3`.
fn parse_column(text str) -> ?Matrix[Frac]:
    data := parse_row(text) ?else return none
    return Matrix[Frac]{rows: data.len(), cols: 1, data: data}

fn report(a &Matrix[%T], b &Matrix[T]):
    print('A =\n%{a}')
    print('det A = %{a.det()}')
    print('A^T =\n%{a.transpose()}')
    print('A * A =\n%{a * a}')
    if a.inverse() |inv|:
        print('A^-1 =\n%{inv}')
        print('A * A^-1 =\n%{a * inv}')
        print('x = A^-1 b =\n%{inv * b}')
    else:
        print('A has no inverse.')

fn main():
    args := os.args()[1..]
    a := parse_matrix(if (args.len() > 0) args[0] else '2 1 -1; -3 -1 2; -2 1 2') ?else:
        eprint('A matrix is rows of numbers split by `;`, all of the same length: `1 2; 3 4`.')
        os.exit(1)
    b := parse_column(if (args.len() > 1) args[1] else '8 -11 -3') ?else:
        eprint('A vector is numbers split by spaces.')
        os.exit(1)
    if a.rows != a.cols or b.rows != a.rows:
        eprint('A is %{a.rows}x%{a.cols} and b has %{b.rows} numbers: give a square matrix and a vector of its size.')
        os.exit(1)
    report(&a, &b)
    if a.map(|f| f.to_float()).inverse() |inv|:
        print('\nIn float, A^-1 =\n%{inv}')
