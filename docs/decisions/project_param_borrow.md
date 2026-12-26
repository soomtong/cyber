# 관리형 매개변수를 +0으로 받을지 (2026-12-26)

상태: [제안] 사용자가 고른다. 성능 계획 2단계 5번(`docs/specs/2026-12-25-perf-next-plan.md`)이다. 1 ~ 4번을 마친
뒤에 쓴다. 조사는 2026-12-26 트리(`4df27fb8`) 기준이다.

## 물음

2 ~ 3번은 함수 안에서 생기는 참조 계수 쌍을 지웠다. 남은 쌍의 다수는 호출 경계에 있다. `str` 인자는 호출한 쪽이 복사해
넘기고(+1), 받은 함수가 끝에서 소멸시킨다. 인라인되지 않는 호출이면 MIR은 이 쌍을 볼 수 없다. 2번 뒤에 남은 몫은 이렇다
(계획 문서 2단계 '진행' 절).

- `map/count`: `HashMap.get_or_put`이 `find_slot(key)`에 키를 +1로 넘기고 `find_slot`이 소멸시킨다. 실행되는 복사 · 소멸
  명령이 1,122만 개 남았다.
- `sort/records`: 비교 클로저 `less(a, b)`가 `Record`(`str` 필드가 있는 구조체)를 값으로 받는다. 함수 값 호출이라
  인라인되지 않는다. 1,420만 개가 그대로다.
- `json/roundtrip`: `Object.set` · `index_of`, `quote`에 남는다.

받은 함수가 매개변수를 옮기거나 저장하거나 캡처하지 않으면 호출한 쪽이 소유를 쥔 채 빌려 주면(+0) 쌍이 사라진다. Swift의
guaranteed 규약, Lean 4와 Koka(Perceus)의 borrowed 매개변수가 이것이다. 무엇을 +0으로 받을지, 그것을 누가 정하는지를
고른다.

## 지금 규약

+0은 이미 있다. 추론하지 않고 타입으로 정한다.

- `isObjectLike()`(`^T`, 함수 값, `src/types.zig:352`)인 매개변수는 호출한 쪽이 소유한다. 지역 변수에서 넘기면 복사하지
  않는다. 전역 · 필드 · 임시에서 넘기면 retain한 사본을 숨은 `_temp`에 두고 문장 끝에서 놓는다
  (`sema_func.ownOrManageArg`, `src/sema_func.zig:1959`). 받은 함수는 소멸시키지 않는다
  (`sema_local.semaDestructLocal`, `src/sema_local.zig:837`). 저장하거나 캡처하거나 반환할 때 retain한다.
- 그 밖의 관리형 타입(`str`, 관리형 필드가 있는 구조체, `^Dyn[T]`, 옵션)은 +1이다. 호출한 쪽이 `semaOwn`으로 복사하고
  받은 함수가 끝에서 소멸시킨다. 임시(호출 결과)는 복사 없이 옮겨 넣는다.
- `^T` +0이 건전한 까닭: 지역 변수만 복사 없이 넘기고, 그 지역 변수를 호출 중에 바꿀 길(`&&x` 인자, `&&x`를 담은 값)은
  N-211의 판정(`sema_move.seqPushPlaceArg`, `earlierBorrows`)이 잡아 사본을 준다.
- `^T` 매개변수에 맞춘 규칙이 흩어져 있다. 대입은 'TODO: Write to a reference parameter.' 오류다
  (`src/sema_assign.zig:1155`, 주석이 '프롤로그에서 복사'를 해법으로 적었다). `move`는 'Cannot move a reference
  parameter.'다. 반환은 암시적 move가 아니라 retain이다. generator는 프롤로그에서 다시 retain한다
  (`sema_local.semaGeneratorPrologue`). fiber의 cancel pad는 매개변수 소멸 규칙을 그대로 따르므로 `^T`를 이미 뺀다.
- 받은 함수의 본문을 호출한 쪽 sema가 볼 수 없다. 본문은 청크의 선언 순서, lazy 본문, 템플릿 인스턴스 생성 순으로
  분석되고 호출의 sema는 시그니처만 본다. 본문 전체를 본 뒤 정할 수 있는 곳은 모든 sema가 끝난 뒤의 MIR뿐인데, 복사와
  소멸은 sema가 이미 IR에 넣었다.
- 간접 호출은 규약이 하나여야 한다. vtable 칸은 구현 함수를 직접 가리킨다(`src/bc_emit.zig:270`). `call_ptr` ·
  `call_union`과 `@call`(spawn · fiber 진입)도 같은 `matchFuncSig` · `ownOrManageArg`를 거친다.
- `#[bind]` 호스트 함수는 C API 계약상 `str` 매개변수를 소유한다(`cl_str_deinit`, `src/include/cyber.h:1073`).
  `str` 매개변수가 있는 `#[bind]`가 약 47개다.

## 고를 것

### 1. 타입으로 정한다: `str`과 hook 없는 값도 `^T`처럼 +0 (권함)

`isObjectLike()`에만 있던 '호출한 쪽이 소유' 규칙을 `str`, 그리고 사용자 `@copy` · `@deinit`이 없고 관리형 필드가
`str` · `^T` · 함수 값 · 이 규칙의 구조체뿐인 구조체 · 옵션으로 넓힌다. 추론하지 않으므로 호출한 쪽은 시그니처만 보고
정하고, 간접 호출 · trait · spawn의 규약도 하나로 남는다.

- 호출한 쪽은 `^T`와 같다. 지역 변수는 복사 없이, 그 밖은 사본을 `_temp`에 두고 넘긴다. 임시는 `_temp`에 두고 호출 뒤
  소멸시킨다. N-211의 판정을 이 타입으로 넓힌다.
- 받은 함수가 매개변수를 바꾸거나(`s = ...`, `s += ...`) 옮기면(`move s`, `move p.name`) 프롤로그에서 한 번 복사해 지역
  변수로 쓴다. 받은 함수가 자기 본문만 보고 정하므로 호출한 쪽은 몰라도 된다. 지금 `^T`의 'TODO' 오류도 같은 방법으로
  닫는다. 저장 · 캡처 · 반환은 지금 `^T`처럼 그 자리에서 복사한다.
- 소비하는 매개변수는 `sink`로 +1을 요청한다(`docs.md` 'sink parameter' 절. 지금은 '없앨 수도 있다'고 적혀 있다).
  임시를 저장하는 함수(`append`, `set`, `insert`, 생성자 성격의 함수)는 +0이면 호출한 쪽 소멸과 받은 쪽 복사가 한 번씩
  늘어난다. core · std에서 그런 함수를 찾아 `sink`를 단다. Swift가 생성자와 setter의 매개변수만 owned로 두는 것과 같다.
- generator는 `^T`처럼 프롤로그에서 다시 소유한다. cancel pad는 이미 매개변수 소멸 규칙을 따른다.
- `#[bind]`는 둘 중 하나를 고른다(아래 '정할 것' 2).
- 비용: 한 규칙을 `isObjectLike()`를 쓰는 열댓 곳(조사 보고의 목록: 소멸, generator, 대입, move 둘, 반환, `holdReturn`,
  `takesKey`, `holdPlaceKeys`, `isLocalRef`, `sema_init`, CT 평가기)에서 함께 넓혀야 한다. 사용자 `@copy` · `@deinit`이
  도는 시점, `meta.trace_retains()`의 수가 바뀐다. hook이 있는 타입은 빼므로 앞의 것은 관찰되지 않는다.

### 2. 받은 함수의 본문으로 추론한다

Lean 4 · Koka처럼 함수마다 매개변수를 소비하는지 보고 +0을 고른다. 모든 sema 뒤 MIR에서 호출 지점과 받은 함수를 함께
고치거나, AST만 보는 구문 판정을 쓴다.

- 상호 재귀는 SCC 고정점이 필요하다. `%T` 템플릿은 타입마다 결과가 다르다.
- 간접 호출 · trait 구현 · 함수 값으로 쓰인 함수(`FuncInfo.escaped`)는 규약이 하나여야 하므로 +1로 고정하거나 thunk를
  만든다. `sort/records`의 비교 클로저가 바로 이 경우라 효과의 절반을 잃는다.
- REPL · 세션의 `carry_funcs`, 미리 컴파일한 바이트코드, 다시 확인하는 본문(`recheck_funcs`)에서 추론 결과가 바뀌면
  이미 만든 호출 지점과 어긋난다.
- 1보다 정밀하지만(저장하는 함수에 `sink`를 달 필요가 없다) 구현과 건전성 부담이 크다.

### 3. 선언으로만: core · std의 뜨거운 함수에 `&str`을 쓴다

규약은 그대로 두고, `find_slot(key &K)`처럼 core · std의 몇 함수만 borrow 매개변수로 바꾼다.

- 언어가 바뀌지 않는다. 바로 할 수 있다.
- 사용자 코드(`sort/records`의 `less`, 스크립트의 보통 함수)는 얻는 것이 없다. `&str`끼리 `==`가 아직 컴파일되지 않는
  틈('`&str` has no `==` operator.')을 먼저 메워야 한다.

## 권하는 것

1을 단계로 나눠 한다.

1. `str` 매개변수만 +0으로 바꾸고, 바꾸거나 옮기는 받은 함수는 프롤로그에서 복사한다. `^T`의 'TODO' 오류도 같이 닫는다.
   core · std에서 임시를 저장하는 함수에 `sink`를 단다.
2. 네 벤치의 실행된 `copy_str` · `dtor_str`(Trace 빌드 `-stats`)과 시간을 잰다. 계획 문서 5절 목표 2와 견준다. 이득이
   작거나 `sink`가 많이 필요하면 멈추고 3으로 돌아간다.
3. hook 없는 구조체 · 옵션으로 넓힌다(`sort/records`의 `Record`).
4. `^Dyn[T]`를 `^T`와 같은 규칙으로 옮긴다. 지금은 +1이다.

2(추론)는 1의 측정 뒤에도 `sink`를 단 함수가 많아 불편할 때만 다시 본다. 3은 1과 겹치지 않으므로 `find_slot`처럼
1을 기다리기 어려운 곳에 먼저 써도 된다.

## 정할 것

1. 1 · 2 · 3 가운데 무엇을 고를지.
2. `#[bind]`의 `str` 매개변수.
   - (가) C API 계약을 +0으로 바꾼다. 호스트 함수가 `cl_str_deinit`을 부르지 않는다. 1.0 전이라 깨지는 변경을 허용한다.
     47개 함수와 `docs.md` C API 절, `lib_test`를 고친다. 규약이 하나로 남는다.
   - (나) `#[bind]`만 +1로 둔다. 호출한 쪽이 시그니처의 `#[bind]`를 보고 복사한다. 함수 값으로 쓰인 `#[bind]`는 +0 규약의
     감싸는 함수를 만든다.
   권하는 것은 (가)다. 규약이 둘이면 함수 값 경로에서 틀리기 쉽다.
3. `sink`를 남길지. 1을 고르면 '없앨 수도 있다'는 문장을 지우고 소비하는 매개변수의 표시로 쓴다.
4. 받은 함수가 바꾸는 `str` 매개변수를 프롤로그 복사로 둘지, 컴파일 오류로 막을지. 권하는 것은 복사다. 막으면 지금 되는
   `s = s.trim()` 같은 코드가 깨진다.

## 지킬 것

- `project_mir_opt.md`의 "지키는 것"(중단 검사 횟수, panic 순서, `undef`, 스택 성장의 포인터 표).
- 비지역 자리에서 오는 +0 인자는 사본을 쥐거나 표시한다. 호출 중에 그 자리가 바뀌면 받은 함수가 해제된 문자열을 읽는다.
  `^T`의 지금 규칙(지역 변수만 복사 없이)을 그대로 따른다.
- 무작위 프로그램 생성기로 바꾸기 전 바이너리와 출력 · panic · 누수를 대조한다.

## 관련

- `docs/specs/2026-12-25-perf-next-plan.md` 4.2절, 2단계 5번, 9절 3번
- `project_rc_pairs_across_calls.md`(호출 너머의 쌍, 런타임 표시), `project_eval_order.md`(N-211 ~ N-213)
- `project_generator_borrow_params.md`, `project_coroutines.md`(cancel pad), `project_last_use.md`(참조 매개변수의 암시적 move 제외)
- `docs/study/06-memory-ownership.md`(`^T` 지역 변수 +0)
