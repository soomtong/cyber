# 호출 · 참조 계수 · 빌림 표시를 VM 명령으로 (2026-12-25)

상태: 구현됨. JIT 계획(`docs/specs/2026-12-24-jit-plan.md`) 3단계다.

## 문제

`shape.area()` 한 번(`^Dyn[T]` 반복 변수의 trait 호출)에 호스트 호출이 다섯 번(`@retain` 2, `@dyn_size`,
`@borrow_push`, `@borrow_pop`), 소멸자 호출이 두 번 붙었다. trait 호출과 함수 값 호출은 매번 Zig 함수를 거쳤다.

## 결정

1. `CALL_TRAIT` · `CALL_PTR` · `CALL_UNION`은 부를 것이 바이트코드면 `vm.c` 안에서 프레임을 만든다(`CALL_FUNC`). 호스트
   함수면 전처럼 Zig로 간다. `vm.c`는 vtable을 `VM.c.vtables`로 읽는다.
2. 32바이트 이하 객체의 할당과 해제는 빈 칸이 있으면 `vm.c`가 목록에서 바로 꺼내고 넣는다(`Heap.c.free_head`). trace
   빌드는 전처럼 Zig 함수를 부른다. 객체마다 기록을 남겨야 하기 때문이다.
3. core의 `@retain` · `@releaseOnly` · `@freeObject` · `@borrow_mark` · `@borrow_mark_dyn` · `@borrow_pop` 호출은 MIR의
   문장(`mir.Intrinsic`)이 되고 명령 하나로 나온다. `if @releaseOnly(x)`는 `release` 하나다.
4. `if opt |x|` · `while opt |x|` · `for xs |x|`는 숨은 옵션(`_opt`)이 가진 `str` · `^T` · `^Dyn[T]` · 함수 값을
   복사하지 않고 `x`로 옮긴다(`sema_stmt.movesToCapture`). `NoCopy` 값은 전부터 그랬다. 다른 값은 그대로 복사한다.
5. `^Dyn[T]` 지역 변수는 `^T`처럼 `release` 문장으로 소멸시킨다. 마지막 참조일 때만 `@destructBox`를 부른다.
6. 범위 `for`의 끝은 명령 하나다(`loop_inc_lt`): 중단 검사, 1 더하기, 비교, 되돌이.

## `^T`와 함수 값도 옮긴다 (N-211, N-219)

처음에는 이 둘을 복사로 두었다. 숨은 옵션이 쥔 여분의 참조가 다른 구멍을 가리고 있었기 때문이다. 옮기면 그 참조가
없어진다. 두 구멍을 닫고 2026-12-25에 옮겼다.

- N-211: `^T`와 함수 값 인자는 지역 변수에서 읽을 때 참조를 세지 않는다(`sema_func.ownOrManageArg`). 뒤 인자가 그 지역
  변수를 바꾸면(`show(r, set(&&r))`) 부르기 전에 객체가 해제됐다. 이제 바뀔 인자를 미리 쥔다(`project_eval_order.md`).
- N-219: 함수 값을 `&OpaqueFunc`로 빌려 주면 빌림의 주인을 잊었다. `var o &OpaqueFunc[...] = f` 뒤의 `move f`나
  `apply(f, &&f)`가 통과했고, 해제된 클로저를 불렀다. 타입을 바꿀 때 주인을 이어 준다(`sema_lit.semaBorrowAsOpaque`).

`call/closure`의 첫 실행이 11.5 ms에서 4.82 ms가 됐다(0.42배). 원시 포인터(`p := *f`)로 캡처를 바꾸는 것은 지역
변수처럼 검사 밖이다. 전에는 숨은 옵션 덕에 캡처만 우연히 안전했다.

## 빌림 표시를 없애지 않은 이유

계획은 "정적으로 안전한 `@borrow_push`를 없앤다"였다. 없애지 않고 싸게 만들었다. trait 호출의 표시는 부른 메서드가
같은 객체를 다른 참조로 바꾸는 것을 막는다(`project_alias_exclusivity.md` 'trait 호출의 수신자 표시'). 메서드가
무엇을 하는지는 실행할 때 정해지므로 정적으로 안전함을 보일 수 있는 자리가 거의 없다. 이제 표시 하나는 명령 두 개다.

## 보이는 변화

- 빌림 충돌의 panic에서 `core ... @borrow_mark` 줄이 빠진다. 사용자의 줄이 맨 위다.
- `^Dyn[T]` 지역 변수의 `@deinit` 안에서 난 panic의 trace에서 `core ... @destruct[^Dyn[T]]` 줄이 빠진다.
- `^T` · `^Dyn[T]` · 함수 값 캡처를 본문에서 다시 대입하거나 옮기면 소멸 시점이 평범한 지역 변수와 같다. 전에는 숨은
  옵션이 블록 끝까지 옛 값을 쥐었다. 복사되는 값은 전과 같다.
- 소멸자 호출이 줄어 fuel 소비가 조금 준다. behavior 시험 1,871개 가운데 50개가 줄었다. 늘어난
  넷은 네트워크와 난수 시험이다.
- `meta.trace_retains()` 같은 계수는 줄어든다. 시험은 `memory/option_capture_order.cy`다.
