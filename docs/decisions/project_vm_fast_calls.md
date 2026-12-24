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
4. `if opt |x|` · `while opt |x|` · `for xs |x|`는 숨은 옵션(`_opt`)이 가진 `str` · `^Dyn[T]`를 복사하지 않고 `x`로 옮긴다.
   `NoCopy` 값은 전부터 그랬다. 다른 값은 그대로 복사한다. `^T`와 함수 값도 복사한다(아래 절).
5. `^Dyn[T]` 지역 변수는 `^T`처럼 `release` 문장으로 소멸시킨다. 마지막 참조일 때만 `@destructBox`를 부른다.
6. 범위 `for`의 끝은 명령 하나다(`loop_inc_lt`): 중단 검사, 1 더하기, 비교, 되돌이.

## `^T`와 함수 값은 옮기지 않는다 (N-211)

`^T`와 함수 값 인자는 지역 변수에서 읽을 때 참조를 세지 않는다(`sema_func.ownOrManageArg`). 뒤 인자가 그 지역 변수를
바꾸면(`show(r, set(&&r))`) 부르기 전에 객체가 해제된다. 전부터 있던 구멍이다. 캡처는 숨은 옵션이 참조를 하나 더 쥐고
있어서 안전한데, 옮기면 그것이 없어진다. 그래서 이 둘은 복사로 두었다. 복사와 해제가 이제 VM 명령이라 비용도 작다.

뿌리를 고치는 안도 시험했다. 인자를 모두 본 뒤, 바뀌었을 수 있는 인자의 복사본을 앞에 만드는 것이다. 리뷰에서 회귀가 나와
넣지 않았다.

- 등록되지 않은 앞의 정수 · 구조체 인자(`f(y, inc(&y), r, same(&&r))`의 `y`)가 바뀐 뒤의 값으로 넘어갔다.
- 뒤 인자의 호출에서 멈춘 fiber를 취소하면 복사본이 샜다. 그 호출의 cancel pad는 복사본보다 먼저 만들어진다.
- `if` 식 인자가 있으면 `scope p ^R` 함수의 결과를 지역 변수에 담지 못했다.

다음에 고칠 때는 모든 자리 인자를 등록하고, 뒤 인자의 호출과 pad를 만들기 전에 복사본을 쥐어야 한다.

## 빌림 표시를 없애지 않은 이유

계획은 "정적으로 안전한 `@borrow_push`를 없앤다"였다. 없애지 않고 싸게 만들었다. trait 호출의 표시는 부른 메서드가
같은 객체를 다른 참조로 바꾸는 것을 막는다(`project_alias_exclusivity.md` 'trait 호출의 수신자 표시'). 메서드가
무엇을 하는지는 실행할 때 정해지므로 정적으로 안전함을 보일 수 있는 자리가 거의 없다. 이제 표시 하나는 명령 두 개다.

## 보이는 변화

- 빌림 충돌의 panic에서 `core ... @borrow_mark` 줄이 빠진다. 사용자의 줄이 맨 위다.
- `^Dyn[T]` 지역 변수의 `@deinit` 안에서 난 panic의 trace에서 `core ... @destruct[^Dyn[T]]` 줄이 빠진다.
- `^Dyn[T]` 캡처를 본문에서 다시 대입하거나 옮기면 소멸 시점이 평범한 지역 변수와 같다. 전에는 숨은 옵션이 블록 끝까지 옛 값을
  쥐었다. 복사되는 값은 전과 같다.
- 소멸자 호출이 줄어 fuel 소비가 조금 준다. behavior 시험 1,871개 가운데 50개가 줄었다. 늘어난
  넷은 네트워크와 난수 시험이다.
- `meta.trace_retains()` 같은 계수는 줄어든다. 시험은 `memory/option_capture_order.cy`다.
