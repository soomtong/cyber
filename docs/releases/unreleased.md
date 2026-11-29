# 0.5.0 이후 변경 (미릴리스)

0.5.0(2026-11-29) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## builtin 타입 이름의 함수, 배타 빌림 안의 infer 매개변수 (2026-11-29)

- 함수가 builtin 타입 이름이면(`fn float()`, `fn int(...)`) 그 모듈의 타입 자리(`-> float`, `[4]int`, `?float`)는 builtin 타입을
  가리키고 호출은 함수를 부른다. 전에는 `fn float() -> float`가 컴파일러를 죽였다(F-223). 다른 이름의 `fn foo() -> foo`는
  'Can not derive type from `foo`. Found `func`.' 오류. 매뉴얼 "Function declaration.".
- 결함 수정: 배타 빌림 안의 infer 매개변수(`fn f(xs &&[]%T)`)가 추론되지 않아 'Expected argument `Infer`, ...' 오류였다(F-224).
- 남은 한계(F-225): infer 자리만 다른 제네릭 오버로드 둘은 같은 시그니처 오류이고, `AsSpan[%T]`는 추론되지 않는다.

## 표준 모듈 `random` (2026-11-29)

- 새 모듈 `use random`: `int(1..=6)` · `int(0..n)`(Range를 받는다, 편향 없음), `float()`([0, 1)), `uniform(lo, hi)`, `chance(p)`,
  `normal(mean, sd)`, `choice(xs) -> ?T`, `shuffle(&&xs)`, `next() -> r64`, `seed(n)` · `seed_os()`. 모듈 함수는 스레드마다 하나인
  생성기를 쓰고, 처음 쓸 때 시스템에서 시드한다. `spawn` 스레드는 다른 스레드의 생성기를 나눠 쓰지 않는다.
- `random.Rng(n)` · `random.Rng()`: 따로 드는 생성기. 메서드는 모듈 함수와 같고 `NoCopy`다(`r2 := rng`는 옮긴다).
- 같은 시드는 모든 버전 · 시스템에서 같은 값을 낸다(매뉴얼의 약속). Xoshiro256++ + SplitMix64 시드, Lemire 정수 범위, 53비트 float,
  Marsaglia polar 정규분포, Fisher-Yates. 값을 바꾸는 릴리스는 호환성 절에 적는다.
- 보안 난수: `secure_bytes(n)`, `secure_int(r)`, `token_hex(n)`. 매번 시스템의 보안 난수원을 읽고, 없으면 panic.
- 잘못된 인자는 panic: 'Empty range: 5..5.', 'Expected finite bounds with lo <= hi, found 2.0 and 1.0.', 'Expected a probability
  from 0.0 to 1.0, found 1.5.', 'Expected a finite mean and a finite sd of 0.0 or more, found 0.0 and -1.0.'.
- 깨지는 변경: `math.random()`을 지웠다. 'Can not find the symbol `random` in `math`. Use `random.float` from `use random`.'
  컴파일 오류다. 전의 것은 프로세스 전체에 생성기 하나라 VM들과 `spawn` 스레드가 잠금 없이 같이 썼고(데이터 경합), 시드를 줄 수 없었다.
  예제 `hello.cy` · `coin_flip.cy`, 웹 플레이그라운드, 매뉴얼의 예를 옮겼다.
- 한계: `choice` · `shuffle`은 `[]T`만 받는다(`Array` · `[N]T`는 아님, F-225).
- 컴파일러 쪽은 위 절(builtin 타입 이름의 함수, `&&[]%T` 추론)이다.
- 매뉴얼 "Random numbers.", 결정 `docs/decisions/project_std_random.md`. 가중치 선택과 비복원 추출은 배열 모듈(`project_std_ndarray_todo.md`)과
  함께 다시 본다.
