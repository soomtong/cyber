# 여러 인덱스 `m[r, c]` (2026-12-04)

상태: 구현됨, 사용자 결정(2026-12-04, "둘 다 지원하는 걸로 진행해줘").

## 계기

Classes 예제(`matrix.cy`)의 `Matrix[T]`가 `m.at(r, c)` · `m.set(r, c, v)`로만 원소를 다뤘다. 소거법 코드가 수식과
멀어지고, `m.set(r, c, m.at(r, c) - f * m.at(k, c))`처럼 같은 자리를 두 번 적어야 했다. 파서는 이미 `a[i, j]`를
`index_expr.args`로 읽고 있었지만 sema가 첫 인자만 썼다.

## 비교

- Python: `m[r, c]`는 튜플 하나를 `__getitem__`에 넘긴다. NumPy가 이 꼴을 표준으로 만들었다.
- Julia · Nim · Mojo: `getindex(m, r, c)` · `[]`(m, r, c) · `__getitem__(self, r, c)`처럼 인덱스가 따로 매개변수다.
- C#: 인덱서 `this[int r, int c]`.
- Rust: `Index<(usize, usize)>`로 튜플 하나를 받는다(`m[(r, c)]`).
- Go · Zig: 연산자 오버로딩이 없어 `m.At(r, c)`.

## 결정

Julia · Nim · C#처럼 인덱스를 따로 매개변수로 넘긴다. Cyber에는 튜플 타입이 없고, 매개변수 이름과 타입이 메서드
시그니처에 그대로 보이는 쪽이 읽기 쉽다.

- `m[r, c]`는 `@index(r, c)`, `m[r, c] = v`는 `@set_index(r, c, v)`, 자리(`&m[r, c]`, `m[r, c] += 1`, 메서드 수신자)는
  `@index_addr(r, c)`다. 한 개일 때의 규칙과 같다.
- 인덱스는 한 번씩, 왼쪽부터 평가한다. `m[f(), g()] += 1`도 `f` · `g`를 한 번만 부른다(`stabilizeOpAssignLeft`가 모든
  인덱스를 임시값에 담는다).
- 개수가 맞지 않으면 '`[]int` takes 1 index in `[]`, found 2.' 제네릭 오버로드는 이 검사에서 뺀다.
- 범위는 슬라이스의 유일한 인덱스다: `a[1..3, 0]`은 'A range is the only index of a slice: `a[1..3]`, not
  `a[1..3, 0]`.' 다차원 슬라이싱은 정하지 않았다(NumPy식 `m[0..2, 1]`은 나중의 일).
- 포인터는 인덱스 하나: 'A pointer takes one index.'
- 한 `[]`에 8개까지(`MaxIndexArgs`). 인자 버퍼를 스택에 두기 위한 한도다.
