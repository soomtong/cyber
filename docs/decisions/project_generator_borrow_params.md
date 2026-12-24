# 제너레이터는 빌림 매개변수를 받지 않는다, `?&T`는 빌림 컨테이너다 (2026-11-08)

상태: 구현됨(`a7418c29`). 발견 이슈 F-14(옛 07장 표의 3번).

## 배경

적을 당시의 선언은 `#[generator]` 속성이었고, 2026-11-11부터
`generator fn f(...)`다(`docs/decisions/project_coroutines.md`의 "선언 모양 변경과 구현" 절). 아래는 지금 문법으로
적는다.

generator는 자기를 만든 호출보다 오래 산다. `generator fn`을 호출하면 본문이 바로 돌지 않고 `^Generator[Fn]`이 돌아온다.
매개변수와 지역 변수는 힙 스냅샷에 들어가고, `next()`마다 소비자 스택 위로 복사되어 이어서 돈다.

그런데 borrow인 `&int` 매개변수는 호출자 스택의 주소다. `fn make(): local := 41; return watch(&local)`처럼 호출자가 끝난
뒤 `next()`를 부르면 스냅샷의 주소가 이미 사라진 프레임을 가리킨다(옛 07장 실습 8 br2: 첫 값 41은 우연히 남은 값, 둘째
값 1은 덮인 값). 보통 borrow가 힙으로 가는 길(`^b`)은 `semaLift`가 'Cannot lift the borrow type `&int`.'로 막는데,
generator의 스냅샷은 그 검사를 거치지 않는다. 같은 이유로 `[&]T`, borrow를 필드로 둔 구조체(`borrow_only`), 메서드의
`&self` 수신자도 같은 구멍이다.

같은 조사에서 `?&int`가 어디서도 borrow로 취급되지 않는 것을 찾았다. `Option` 타입이 `borrow_only`를 자식에서 물려받지
않아 `^(?&int(&x))` lift, `scope` 없는 `-> ?&int` 반환, generator 매개변수가 모두 통과했다.

## 결정

1. `generator fn`의 매개변수는 `borrow_only` 타입이면 컴파일 오류다. 수신자(`&self`)도 매개변수라 같다. 오류 문구는 'A
   `generator fn` cannot take the borrow type `&int` as a parameter. The generator outlives the call, so pass an owned
   value or a `^T` pointer instead.'다. 검사는 시그니처를 만드는 곳(`sema_resolve.resolveGeneratorSig`)에서 하므로
   호출되지 않은 선언도 잡는다. 본문의 지역 변수를 가리키는 borrow는 4번이 막는다. `^T`와 값 타입(`int` · `str` ·
   `^ArrayStore[int]` 등)은 그대로다. 기존 테스트 `concurrency/generator.cy`는 모두 `^T` 또는 값이다.
2. `?T`는 `T`가 `borrow_only`면 자신도 `borrow_only`다(`sema_type.zig` `resolveOptionType`). 이로써 `?&T`에는 `&T`와
   같은 제한이 걸린다.
   - lift할 수 없다('Cannot lift the borrow container type `?&int`.').
   - 반환하려면 `scope`가 필요하다. `fn f(scope a &int, some bool) -> scope ?&int`는 된다.
   - REPL 최상위 지역 변수로 이월할 수 없다.
   - generator 매개변수가 될 수 없다.
3. core의 `fn Option[] :: @init(x Self) -> Self`는 `scope x Self -> scope Self`로 바꿨다. 2번 때문에 `?&int(&a)`가
   'Returning a borrow container requires a `scope` modifier.'로 막혔기 때문이다. 다른 인스턴스(`?int(5)` ·
   `?str('abc')`)에는 영향이 없다(`control_flow/if_unwrap.cy` 등 통과). core · std · 테스트에 `?&T`를 쓰는 곳은 없었다.
4. generator의 지역 변수를 빌린 것은 `yield`를 건너 살 수 없다. 프레임은 `yield`에서 힙에 저장되고, 소비자가 `next()`를
   부르는 자리, 곧 스택의 다른 위치로 복원된다. 그래서 지역 변수를 가리키는 borrow는 옛 자리를
   가리킨다(`p := &x; yield p.*; x = 100; yield p.*`를 더 깊은 스택에서 재개하면 쓰레기 값). `yield` 문장에서 borrow가
   남은 지역 변수가 있으면 오류 '`x` is borrowed across a `yield`. A generator moves its variables while it waits, so a
   borrow of one cannot be used after `yield`. Borrow it again after the `yield`, or keep the value in a `^T`.'를 낸다.
   - 그 `yield` 문장이 borrow를 담은 지역 변수의 이름이 나오는 마지막 문장이면(`yield p.*`가 끝) 된다. borrow는 비어휘적
     lifetime으로 그 문장 뒤에 끝나고, 값은 기다리기 전에 읽힌다.
   - `^T` 지역 변수를 거친 borrow(`acc := ^Acc{..}; r := &acc.sum`)는 된다. 가리키는 곳이 힙이라 프레임과 함께 옮겨지지
     않는다.
   - `yield` 뒤에 다시 빌리면 된다.

## 구현 메모

- `src/sema_resolve.zig` `resolveGeneratorSig`(함수 선언 해석의 `has_generator` 분기가 부른다): AST
  매개변수(`decl.params`, 템플릿 매개변수 건너뜀)와 `sig.params()`를 나란히 돌며 `info.borrow_only`면 `reportErrorFmt`를
  부른다(위치는 매개변수 노드).
- `src/sema_type.zig` `resolveOptionType`:
  `option_t.base.info.borrow_only = option_t.child_t.info.borrow_only`(`ex_borrow`도).
- `src/sema_stmt.zig` `checkNoBorrowAcrossYield`(`yield` 문장에서): generator의 지역 변수 중 `active_borrows` ·
  `active_ex_borrows`가 남은 것을 찾는다. `^T` 지역 변수는 건너뛰고, 그 문장 뒤에 끝나는 borrow(`borrowsEndAtStmt`)만
  남았으면 통과한다.
- `src/builtins/core.cy` `Option.@init`에 `scope`를 붙였다. 오류 메시지의 시그니처가
  `fn @init(scope ?int) -> scope ?int`로 바뀌어 `core/optionals_incompat_value_error.cy`의 기대 텍스트를 고쳤다.
- 테스트(behavior):
  - `concurrency/generator_borrow_param_error.cy`(`&int`).
  - `concurrency/generator_borrow_option_param_error.cy`(`?&int`).
  - `memory/lift_borrow_option_error.cy`(`^opt`).
  - `memory/scope_return.cy`에 `scope ?&int` 반환의 some · none 케이스.
  - `concurrency/generator_borrow_across_yield_error.cy`.
  - `concurrency/generator_borrow_before_yield.cy`(끝나는 borrow, 다시 빌리기, `^T` 지역 변수).
- 재현(scratchpad): br2(`&int`)는 41 · 1 대신 컴파일 오류를 낸다. `[&]int`, `&Foo` 수신자, `&int` 필드 구조체 `Holder`,
  `?&int`도 모두 오류다. `^int, int, str` 매개변수의 generator는 그대로 `44`를 낸다.

## 빌림을 담는 합성 타입

1번은 `borrow_only`에 기대므로 borrow를 담는 타입마다 이 플래그가 전파되어야 한다. 지금 전파하는 곳은 다음과
같다(`src/sema_type.zig`, 모두 `borrow_only`와 `ex_borrow`를 같이).

- 구조체: 필드에서(`has_borrow_child`).
- Option `?T`: `resolveOptionType`(이 문서의 2번).
- Result `!T`: `resolveResultType`.
- vector `[N]T`: `resolveVectorType` · `resolvePartialVectorType`(`[2]&int`).
- choice: 페이로드에서(`declare_choice_cases`). `case some &int`가 있는 choice는 borrow 컨테이너라 `scope` 없이 반환할
  수 없고('Returning a borrow container requires a `scope` modifier.') lift할 수 없다('Cannot lift the borrow container
  type `Peek`.'). 테스트 `memory/return_borrow_choice_scope_missing_error.cy`, `memory/lift_borrow_choice_error.cy`.

힙 버퍼의 원소(`[]&int`, `Array[Holder]`)는 전파하지 않고 거절한다(`project_borrow_model.md`의 R3).
