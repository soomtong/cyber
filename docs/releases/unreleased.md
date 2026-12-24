# 0.5.15 이후 변경 (미릴리스)

0.5.15(2026-12-24) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 오류 문구

- 컴파일 오류, panic, 표준 모듈과 CLI의 오류 문구 670여 개를 다시 썼다. 첫 문장은 무엇이 잘못됐는지, 다음 문장은 어떻게 고치는지를
  말하고 마침표로 끝난다. 조건과 위치는 그대로다. 규칙은 `docs/writing-guide.md`의 오류 문구 절.
  - 이름만 있던 panic이 문장이 됐다: 'OutOfBounds' → 'Out of bounds.', 'InvalidArgument' → 'Invalid argument.',
    'MissingKey' → 'The map does not have this key.', 'Out of bounds index: 5' → 'The index 5 is out of bounds.'
  - 'Expected exclusive access. There is another active borrow to `a`.' → 'This needs exclusive access to `a`, but another borrow of
    it is alive.'
  - 'Missing return statement.' → 'A path through this function ends without a `return`. Return a value on every path.'
  - `Can not` · `can not`는 `cannot`으로, `got` · `Found`는 `found`로 통일했다.
  - 깨지는 변경: 오류 문구를 글자로 비교하는 도구 · 테스트는 고쳐야 한다. `error.OutOfBounds`, `error.InvalidArgument` 같은 오류 값과
    `os.Error`의 이름은 바뀌지 않았다.

## 컴파일러

- 전역 `^T`가 가리키는 값의 리스트에서 `span()`으로 얻은 원소를 빌려 넘기는 호출(`one(&g.xs.span()[0])`)과 그런 원소의 `span()`을 도는
  루프(`for g.rows.span()[0].span() |x|:`)가 컴파일된다. 전에는 'Internal error: the code generator does not cover `address_of` in
  `main`.'이었다. 필드에 든 참조(`&h.next.xs.span()[0]`)와 `^[]T`의 원소(`&p.rows[0].span()[0]`)도 같다. 지역을 거칠 때처럼, 호출이나
  루프가 도는 동안 그 리스트를 바꾸면 panic이다.
  - 빌림을 검사하려면 참조를 한 번 더 읽어야 한다. 호출, 계산한 인덱스(`&h.es[i - 1].r.xs.span()[0]`), 상수가 아닌 `str` 키나 `hash`를
    정의한 키(`&g.m[s].xs.span()[0]`)로 읽는 참조는 그럴 수 없어 컴파일 오류다. 참조를 먼저 지역에 담는다(`n := g.m[s]`).
- `span()`의 원소나 지역에 담는 빌림을 만든 뒤 같은 문장에서 다음 코드가 돌면 컴파일 오류다. 전에는 그 코드가 빌린 자리를 바꾸면
  해제된 메모리를 읽었다. 보통 함수 호출에 있던 규칙과 같고, 코드가 실제로 무엇을 바꾸는지는 보지 않는다.
  - `hash`나 `==`를 정의한 키로 맵 읽기: `two(&h.xs.span()[0], m[K{k=1}])`, `print(h.xs.span()[im[k]])`
  - 프로그램이 정의한 `@init` · `@index` · `@index_addr`: `two(&h.xs.span()[0], C(5).k)`
  - `==`를 정의한 타입을 담은 옵션 · choice · 구조체의 `==`: `two(&h.xs.span()[0], if (a == b) 1 else 2)`
  - `Display`를 구현한 타입의 `str(x)`, `hash`를 정의한 원소의 `Set[K]{...}`: `p, n := &h.xs[0], str(d)`
  - `@copy`를 정의한 타입의 값이나 그런 값을 담은 값의 복사: `two(&h.xs.span()[0], if (W{c=c, n=5}.n > 3) 1 else 2)`
  - 먼저 계산할 값을 앞 문장으로 옮긴다(`n := m[K{k=1}]`).
- 값 옵션의 payload에서 빌린 원소 뒤에 그 옵션을 바꿀 수 있는 인자가 오면 컴파일 오류다(`two(&h.o.?.xs.span()[0], change())`). 전에는
  해제된 메모리를 읽었다.
