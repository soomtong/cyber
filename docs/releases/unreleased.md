# 0.5.11 이후 변경 (미릴리스)

0.5.11(2026-12-14) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 코드 생성

- 바이트코드를 중간 IR(MIR, `src/mir_lower.zig` · `src/mir_bc.zig`)을 거쳐 만든다. 레지스터를 지역의 수명으로 배정하고 복사를
  합쳐 핫 루프가 빨라졌다(벤치 for −9%, heap −10%, 나머지 ±3%). 대신 컴파일이 느려졌다: `use os` + `print(1)` 시작이 약 +9%(0.8 ms),
  큰 스크립트의 `cyber compile`이 +26 ~ +37%. `cyber compile`의 바이트코드 덤프 모양도 바뀐다. 의미 · 진단 · 스택 트레이스는 같다.
  wasm32 빌드(4바이트 포인터)도 같은 경로로 만든다. 옛 경로만 쓰려면 소스 빌드에 `-Dmir=false`
  (`docs/decisions/project_mid_ir.md`).

## 수정

- 람다가 잡은 `^T` · 빌림 지역에 람다 안에서 대입하면(`n = ^5`) 코드 생성 단계의 내부 오류 'error.Unsupported'로, 그 변수
  자체를 빌리면(`rd(&n)`, `&&n`) 'TODO: captured'로 컴파일이 멈추던 것: 이제 의미 분석의 오류다. 람다는 참조 · 빌림의 사본을
  가지므로(값 캡처와 같은 규칙) 대입은 'Cannot assign to `n` in the lambda. The lambda keeps its own copy of the reference `n`, ...',
  빌림은 'Cannot borrow `n` itself in the lambda: ...'. 공유한 값은 전처럼 `n.* = v` · `n.x = v`로 바꾼다. 깨지는 변경은 아니다(전에도
  컴파일되지 않았다, findings N-85).
  같이 고친 것: 구조체 필드 기본값 안의 람다가 리터럴을 쓴 함수의 지역과 같은 이름인 전역에 대입하면(`k = 7`) 그 지역을 잡은
  사본으로 보아 'Cannot assign to `k` in the lambda ...'로 거부하던 것. 이제 전역에 대입한다. 람다 안에서 잡은 `^T`로 `switch n:`을
  쓰거나 잡은 클로저를 `&OpaqueFunc` 파라미터에 넘기면 'TODO: captured'로 멈추던 것도 이제 된다.
- 몸체 없는 `case`(다음 case로 넘어감)가 마지막 case이거나 바로 뒤가 `else`면 컴파일러가 panic 'access of union field
  'jumpToEndPc' while field 'pc' is active'로 멈추던 것: 이제 컴파일 오류 'A case without a body needs a `case` after it to fall
  through to.'다. 깨지는 변경은 아니다(전에도 컴파일되지 않았다).
- `cunion`과 `[..N]T`의 `==` · `!=`가 코드 생성 단계에서 'Unsupported comparison: U'로 거부되던 것: 이제 의미 분석의 오류
  '`U` has no `==` operator.'다. 어느 case를 담았는지 모르는 C union과 원소 비교가 정해지지 않은 부분 벡터는 비교할 수 없다.
- 양쪽이 모두 돌아오지 않는 호출인 비교(`panic('a') == panic('b')`)가 'Unsupported comparison: never'로 컴파일되지 않던 것: 이제
  왼쪽이 panic한다.

- wasm32 빌드(playground)에서 포인터 비교(`p == none`, `p != q`), `?^T`의 none 검사, `.?`가 가끔 틀리던 것: 4바이트 포인터는
  레지스터의 아래 절반만 값인데 비교가 위 절반까지 봤다. 호스트 함수가 돌려준 포인터의 위 절반에는 앞서 쓴 값이 남아, 끝난
  fiber가 없는 `scope`를 떠날 때 없는 fiber를 취소하려다 멈추기도 했다(findings N-99).
- 제너레이터를 `return v`로 값과 함께 끝내면 `for`나 `collect()`가 그 값 다음 `next`에서 'Generator is already done.'으로
  panic하던 것: 이제 `return v`의 값을 준 다음 `next`가 `none`을 한 번 더 주고 제너레이터를 끝낸다. 그래서 루프가 그 값까지
  받고 멈춘다. `return v` 직후의 `status()`는 `.done`이 아니라 `.suspended`다.
- 제너레이터 함수를 함수 값으로 부르면(`make := points`, `g := make(2, 'q')`) 제너레이터의 프레임이 호출자의 지역을 덮어
  'Retaining untracked heap object' abort나 'Generator is already running.'으로 끝나던 것: `yield`하는 `?T`가 생성기 포인터보다 넓은
  제너레이터(`-> int`, 구조체 등)에서 났다. 이제 함수 값 · 함수 union · trait 호출도 직접 호출처럼 넓은 반환 칸을 잡는다(findings
  N-94).
- 제너레이터를 돌려주는 일반 함수(`fn make() -> ^Generator[...]`, 그 안에서 제너레이터를 불러 돌려줌)의 결과를 호출자가 엉뚱한
  자리에서 읽던 것: 'Retaining untracked heap object' abort나 'Segmentation fault'로 끝났고, 스택에 남은 값에 따라 우연히 통과하기도
  했다. 호출자는 반환 칸을 제너레이터의 `?T` 크기로 잡는데 함수는 제너레이터 함수일 때만 그만큼 잡았다. 이제 반환 타입이
  `^Generator[...]`인 함수는 모두 같은 크기를 잡는다(findings N-97).
- 범위 case가 음수로 시작하면(`case -5..5`, `case (-5)..(-1)`) 'Integer literal does not fit the target type.'로 컴파일되지 않던 것:
  범위 끝값의 음수 리터럴을 부호 없는 수로 읽었다. 이제 된다(findings N-93).
- 좁은 정수(`i8`, `r8` 등) `switch`의 범위 끝값이 그 타입을 넘으면 비교할 때 잘려 엉뚱한 값과 맞던 것: `i8`의 `case 6..1000`이
  `6..-24`가 되어 50과 맞지 않았다. 이제 컴파일 오류 'Range end `1000` does not fit `i8`.'다(시작은 'Range start ...'). 깨지는
  변경: 지금까지 컴파일되던 이런 범위가 오류가 된다. `r64`의 범위 끝값은 `r64` 값으로 읽고 부호 없이 비교한다: 전에는
  `case 1..0xffff_ffff_ffff_ffff`가 'Expected range start `1` <= range end `-1`.'로 거부됐다(findings N-93).
- 지역의 빌림을 담은 `[..N]&T`(`pv := [..3]&int{&x, &y}`)가 깊은 호출로 스택이 옮겨진 뒤 옛 스택을 읽던 것: 42 대신
  `6148914691236517205`나 'Integer overflow'가 나왔다. 이제 `[N]&T`처럼 원소의 주소도 스택 이동 때 고친다(findings N-95).
- 크기 0 전역(`global GV void = tick()`, 필드가 `void`뿐인 구조체, `[0]int`)이 컴파일러 panic 'integer does not fit in destination
  type'으로 멈추던 것: 이제 된다(findings N-82).

- trait 객체(`^Dyn[T]`)나 함수 값(`Func`)을 부르는 호출의 인자가 그 자리를 바꾸면 해제된 객체로 호출하던 것: `h.s.grow(replace(h))`
  (`replace`가 `h.s`에 새 값을 대입)가 엉뚱한 값을 읽었고, `h.f(rf(h))`는 'Segmentation fault'였다. 이제 호출은 인자 전에 읽은
  옛 값을 끝까지 쥐고 부른 뒤 놓는다(findings N-87). 별칭(`h2 := h`)이나 전역을 거쳐 바꾸거나, 미리 만든 `&&` 빌림으로 바꾸거나,
  불린 함수 자신이 전역 수신자를 바꾸는 꼴(`G.area()`의 본문이 `G`에 대입)도 같다.
- `cunion` case에 스택 주소를 담은 채(`R.p(&x)`, `Ptr[int]` case) 깊은 호출로 스택이 옮겨지면 옛 스택을 읽던 것: 42 대신
  `6148914691236517205` 같은 값이 나왔다. 이제 union의 모든 case가 포인터를 담을 수 있는 자리를 스택 이동 때 고친다. 태그가 없어
  정수 case도 같은 자리면 보는데, 값이 옮겨진 스택 범위 안일 때만 바뀐다(findings N-89).
- 호출 결과의 `cunion` case를 인덱싱하거나 인자로 넘기면(`mku().v[1]`, `id(mku().h)`) 'CompileError: TODO'로 멈추던 것: 이제
  구조체 결과의 필드처럼 읽는다(findings N-88).
- 임시 값의 필드나 `cunion` case에 대입하면(`mk().a = 3`) 'CompileError: TODO'였고, `mk().a += 3`은 오류 없이 쓰기를 버렸다. 이제
  둘 다 컴파일 오류 'Cannot assign to a field of a temporary value. Assign the value to a variable first.'다. 참조 결과
  (`^T` · `&&T`)의 필드 대입은 그대로 된다. 깨지는 변경: 지금까지 조용히 컴파일되던 `f().x += 1`(값 결과)이 오류가 된다. 한 단계
  깊은 꼴(`mk().i.a += 3`, 임베드 필드, 구조체 안 `cunion` case)도 같다. 임시 값 안 배열의 원소 대입(`mk().v[1] = 5`,
  `mku().v[1] += 5`)은 'Cannot assign to an element of a temporary value. Assign the value to a variable first.'다.
- 갈래 결과(`!else`, `?else`, `if` 식, `or`)를 구조체 · 리스트 리터럴의 필드나 인자로 준 뒤 뒤 필드의 호출에서 fiber가 cancel되면
  그 결과가 새던 것: `W{b=rget(3) !else panic('x'), n=susp()}`가 'Reference cycle: ... `Res` x1'로 끝났다. 이제 갈래 결과는
  소비자에게 옮겨지기 전까지 cancel pad가 소멸한다(findings N-91).
- `^T{...}`의 필드 호출에서 fiber가 cancel되면 이미 만든 상자가 새던 것(`^Res{id=susp()}`): 이제 상자는 필드를 다 계산한 뒤
  만든다(findings N-92).
- `if` 식의 한 갈래가 일찍 끝나면 아직 쓰지 않은 결과를 해제하던 것: `x := if (c) mk(6) else bad()!`에서 `bad()`가 오류를 돌려주면
  'panic: attempt to use null value' 또는 'double free'로 끝났다. 갈래 안에서 `suspend`한 fiber를 cancel해도 같았다. 이제 `if`
  식의 결과는 `!else`처럼 갈래가 쓴 뒤에만 살아 있다(findings N-90).
- 스택 값을 빌린 trait 객체(`var s &Dyn[Shape] = &sq`)를 쥔 채 스택이 커져 옮겨지면 수신자가 해제된 스택을 가리켜, 그 뒤 메서드
  호출이 엉뚱한 값을 읽거나 'write after free'로 끝나던 것: 이제 trait 객체의 수신자도 스택이 옮겨질 때 고친다(findings N-86).
- 함수 프레임의 32768번째 칸 뒤에 놓인 지역(큰 `[N]T` 지역들 뒤)을 람다가 캡처하면 다른 칸을 캡처해 실행 중 'Segmentation
  fault'로 끝나던 것: 이제 컴파일 오류 'A lambda can capture only the locals in the first 32768 slots of a function frame. ...'다.
- 관리 타입 자리에 대입할 때 자리의 호출이 두 번 돌던 것: `v[next(c)] = ^Res{...}`가 `next`를 두 번 불러 한 원소를 해제하고 다른
  원소에 써서 'panic: Double free.'로 끝났다. `v[next(c)].r = ...`, `[N]?str` 원소, `pick(c).* = ...`도 같았다. 이제 자리는 우변
  뒤에 한 번 계산하고, 새 값을 쓴 뒤 옛 값을 소멸한다(findings N-68).
- 같은 순서 변경으로 옛 값의 `@deinit`이 `suspend`하고 fiber가 cancel되면 자리의 값을 두 번 해제하던 것(`p.* = v`, N-66)도 고쳤다.
- 참조를 거친 인덱스 대입이 `@set_index`를 두 번 부르던 것: `q := ^[]Pair{...}; q[0] = mkp(9)`가 새 값을 두 번 써서 바로
  소멸하고 함수 끝에서 'panic: Double free.'로 끝났다. 관리 값이 아니어도 사용자 `@set_index`가 두 번 돌았다(`b ^Box`의 `b[0] = 5`).
  `g.*.x = v` 꼴의 `@set` 훅도 같았다. 수신자를 표시하는 호출을 다시 내보내던 것이다(findings N-74).
- 관리 타입 전역에 대입하거나(`GS = mk(2)`, `GH = none`) 이동해 낸 멤버에 다시 대입할 때(`h.in = T2{...}`) 옛 값의 `@deinit`이
  `suspend`하고 fiber가 cancel되면 'panic: Double free.'로 끝나던 것: 이제 이 둘도 새 값을 쓴 뒤 옛 값을 소멸한다(findings N-72).
  옛 값의 `@deinit`은 이제 전역에서 새 값을 본다.
- 받는 쪽 포인터를 읽는 시점이 플랫폼마다 다르던 것: `h.p.n = seth(&&h, b)`(`seth`가 `h.p`를 바꿈)가 64비트에서는 새 포인터에,
  wasm32에서는 옛 포인터에 썼다. 이제 받는 쪽이 지역에서 필드 · `p.*`로 닿는 자리면 포인터를 우변 뒤에 읽는다(findings N-64).
- 구조체 멤버를 이동해 낸 뒤(`move h.a`) 호출을 하나 지나서 그 멤버를 넘기거나 다시 대입하는 자리에서 fiber가 cancel되면
  이동한 멤버를 다시 해제하거나 새 멤버가 새던 것(findings N-75).
