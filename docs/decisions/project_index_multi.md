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
  `a[1..3, 0]`.' 다차원 슬라이싱은 정하지 않았다(NumPy식 `m[0..2, 1]`은 나중의 일). 2026-12-21 사용자 타입에서는 풀었다(아래 절).
- 포인터는 인덱스 하나: 'A pointer takes one index.'
- 한 `[]`에 8개까지(`MaxIndexArgs`). 인자 버퍼를 스택에 두기 위한 한도다.

## 범위가 섞인 인덱스 (2026-12-21)

사용자 결정(2026-12-21, 0.6 배열 모듈 준비 계획 승인): `!=` 내부 오류 수정 다음 단계. numpy의 `a[0:2, 1]` · `a[:, j]`에 해당한다.

- 사용자 타입에서 범위가 다른 인덱스와 섞이면 `Range` 값으로 넘긴다: `g[0..2, 1]`은 `@index(0..2, 1)`, `g[.., 0] = v`는
  `@set_index(0..int.max, 0, v)`. 받는 메서드가 `Range` 매개변수를 선언한다. 범위 하나만 있는 `g[1..3]`은 전처럼 `@slice`.
- 열린 범위: 시작이 없으면 `0`, 끝이 없으면 `int.max`. 새 타입(Python `slice(None)`, Rust `RangeFull` · `RangeFrom`)을 두지
  않고 `Range` 하나로 오버로드를 한 벌만 쓰게 했다. 받는 쪽은 `Range.within(n)`으로 `int.max` 끝을 길이 `n`으로 바꾸고 범위
  밖은 슬라이스와 같은 문구로 panic한다. 대가: `0..int.max`를 직접 쓴 것과 `..`를 구별하지 못한다(뜻이 같아 문제 삼지 않음).
- 내장 슬라이스 · 배열 · span · 문자열 · 포인터(core 청크에 선언된 타입)는 전처럼 범위를 홀로만 받는다. 수신자가 `&T` ·
  `&&T` · `^T`이면 가리키는 타입으로 판단한다.
- 구현: `sema_access.checkRangeIndexes`가 수신자 타입을 보고 막고, `Chunk.range_index_expr`에 인덱스 식을 걸어 두면
  `sema_expr`의 `.range`가 그 인자 노드일 때만 `semaRangeIndex`로 열린 끝을 채운다. 인자 속의 다른 범위(`g[f(1..), 0]`)는
  노드가 달라 영향이 없다. `+=` 안정화(`stabilizeOpAssignLeft`)는 범위의 시작 · 끝을 한 번만 평가한다.
- 미룸: `..=n`(시작 없는 포함 끝)은 슬라이스에서도 파싱되지 않는다. step(`(0..10).step_by(2)`는 `RangeStep` 값이라 이미
  일반 인자로 넘어감)과 다차원 슬라이싱의 뷰 타입은 0.6 배열 모듈에서 정한다.
