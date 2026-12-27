# 관리형 매개변수를 +0으로 받을지 (2026-12-26)

상태: [결정] 1(타입으로 정한다)을 골랐다(2026-12-27). `str`부터 한다. '정할 것'은 권한 대로 정했다. `#[bind]`는 C API
계약을 +0으로 바꾸고(가), `sink`는 소비하는 매개변수의 표시로 남기고, 받은 함수가 바꾸는 매개변수는 프롤로그에서
복사한다. 성능 계획 2단계 5번(`docs/specs/2026-12-25-perf-next-plan.md`)이다. 조사는 2026-12-26 트리(`4df27fb8`)
기준이다.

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

## 결과 (2026-12-27, `str`)

- 규칙: `Type.lentByCaller()`(`^T`, 함수 값, `str`)인 매개변수는 호출한 쪽이 빌려 준다. 제너레이터와 `sink` 매개변수는
  전처럼 +1이다. 호출한 쪽은 소유하지 않은 지역 변수와 문자열 리터럴을 그대로 넘기고, 그 밖의 값은 숨은 지역 변수에
  쥐었다가 호출 뒤에 놓는다(`sema_func.ownOrManageArg`).
- 바꾸는 매개변수: 본문이 대입하거나 `&&`, `*`로 잡으면(`sema_move.replacesVar`) 프롤로그에서 복사하고 소유한다
  (`sema_local.lendParams`). 모든 빌린 매개변수에 `lent`를 먼저 찍은 뒤 복사를 만든다. 복사는 `@copy` 호출이라 cancel
  pad를 만드는데, 그 pad가 아직 표시되지 않은 매개변수를 소멸시키면 fiber를 취소할 때 두 번 해제한다. pad 캐시의
  서명에도 `lent`를 넣었다.
- 옮기는 매개변수: 처음 안은 `move`도 프롤로그 복사로 두는 것이었다. 소스로 미리 보는 검사가 `#if`의 꺼진 갈래에 있는
  `move key`(`Map.get_or_put`, `@index_addr`)까지 세어 `map/count`의 복사가 오히려 늘었다. 그래서 옮기는 자리에서
  복사해 그 사본을 옮기고 매개변수를 죽은 것으로 표시한다(`sema_move.semaMove`).
- `sink`는 소비하는 매개변수의 표시로 남긴다. `docs.md`의 '없앨 수도 있다'는 문장을 지우고 `move`와의 역할 구분(호출하는
  쪽이 정하면 `move`, 함수가 정하면 `sink`)으로 바꿨다. `sink`는 호출한 쪽의 지역 변수를 옮겨 가므로 append 같은
  함수에 달면 호출한 쪽의 코드가 깨진다.
  인라인된 append가 받은 임시를 다시 복사하는 것은 MIR이 옮김으로 바꾼다(아래).
- 앞 인자로 빌려 준 지역 변수를 뒤 인자가 옮기면(`two(x, eat(move x))`, 마지막 사용의 암시적 이동 포함) 앞 인자를 먼저
  복사해 쥔다(`sema_move.noteMovedRef`). `^T`에도 있던 구멍이다.
- 맵의 `str` 키: 지역 변수 키를 더는 복사해 넘기지 않으므로, 키의 자리를 돌려주는 호출(`via(&g.m[s])`)은 키를 숨은
  지역 변수 `_key`에 복사해 쥔다(`sema_move.lentKeyToHold`).
- MIR(`mir_pair`): 인라인된 매개변수는 호출한 쪽 값의 비트 사본(`z = copy o`)이 된다. 세 가지를 더했다.
  - `aliasOf`: 비트 사본은 원래 값의 쌍을 막지 않는다.
  - `moveFromAlias`: 호출한 쪽이 끝내는 임시의 별칭을 복사하면(`res += self[i..found]`) 복사 대신 옮긴다.
  - 별칭 접기: 같은 블록 안에서 `o`가 바뀌기 전에만 쓰이는 `z`는 `o`를 읽는다(`find_slot`의 `mov_3`). `z`의 주소를
    받는 호출이 있으면 접지 않는다. 그 호출이 `z` 안을 가리키는 포인터를 돌려주면(`&z[1]`, `scope` 반환) 접은 뒤에는
    그 포인터가 바뀐 `o`를 읽는다.
- C API: 호스트 함수는 `str` 매개변수를 놓지 않는다(`cl_str_deinit` 없음). 내장 · 표준 모듈 46개 함수와 예제를 고쳤다.
- 측정(Debug Trace 빌드 `-stats`, 실행된 `copy_str` · `dtor_str`(`_l`) 합과 `nops`를 뺀 명령 수):

  | 벤치 | 복사 · 해제 전 | 후 | 명령 전 | 후 |
  | --- | --- | --- | --- | --- |
  | map/count | 11,222,858 | 7,222,870 | 259.9M | 242.4M |
  | text/lines | 2,520,578 | 2,320,570 | 100.2M | 91.2M |
  | sort/records | 14,197,396 | 14,197,399 | 153.1M | 153.1M |
  | json/roundtrip | 4,916,820 | 4,100,153 | 280.8M | 277.0M |

  ReleaseSafe 시간(번갈아 9회 중앙값): `map/count` 20.56 → 19.82 ms(-3.6%), `text/lines` 7.98 → 7.84(-1.7%),
  `json/roundtrip` 23.23 → 23.05(-0.8%). 나머지 벤치는 오차 안이다. 별칭 접기가 없을 때는 `map/count`가 2.7% 느렸다.
  복사는 줄었지만 인라인된 매개변수의 `mov_3`가 늘었기 때문이다.
- `sort/records`는 그대로다. 복사는 `Record`(hook 없는 구조체)의 필드에서 나온다. '권하는 것' 3이 다룬다.
- 시험: `src/test/memory/str_param_lent.cy`, `src/test/concurrency/fiber_cancel_lent_str.cy`.

## 결과 (2026-12-27, 구조체)

'권하는 것' 3을 했다. 옵션과 choice는 아직 +1이다.

- 규칙: `Struct.lent()`(`src/types.zig`, 타입마다 한 번 셈). 관리형 구조체이고, 관리형 필드가 모두
  `lentByCaller`(`str`, `^T`, 함수 값, 이 규칙의 구조체)이며, 그 구조체와 어느 깊이의 필드에도 프로그램의 `@copy`와
  `@deinit`이 없고, `NoCopy` · 빌림 · cstruct가 아닐 것. 복사와 해제가 프로그램 코드를 돌리지 않으므로 누가 하는지가
  보이지 않는다. `Type.lentValue()`는 그중 참조가 아닌 것(`str`과 이 구조체)이다.
- 바꾸는 매개변수(`sema_move.changesValue`): 구조체는 멤버에 쓰는 것도 호출한 쪽의 값을 바꾼다. 대입 · `+=` · `&&` ·
  `*` · `move`의 자리가 매개변수나 그 멤버 · 원소이거나(`meta.access(p, 'name')` 포함), `&&` 수신자를 받을 수 있는 메서드나
  연산자(`p.bump()`, `p << x`, `!p`, `p[0]`)를 부르면 프롤로그에서 복사한다. 메서드는 이름으로 그 구조체와 필드 타입에서
  찾고, 아직 정해지지 않은 메서드는 받는 것으로 본다.
- 안전망: 예측이 놓친 쓰기는 조용한 해제 뒤 사용이 되므로 내부 컴파일 오류로 막는다. IR이 빌린 매개변수(`ir.Buffer.lent`)
  의 관리형 멤버를 `&&`로 빌리거나 `set_field`로 쓰거나 멤버를 옮기면 'Internal error: a lent parameter is written.'이다.
  관리형 데이터가 없는 멤버의 쓰기(`p.st.flip()`, enum)는 받은 함수의 비트 사본에만 닿으므로 허용한다.
- 앞 인자로 빌려 준 구조체의 멤버를 뒤 인자가 `&&`로 바꾸면(`two(x, swap(&&x.name))`) 앞 인자를 복사해 쥔다(빌림 뿌리의
  `replaces`). 같은 호출에서 수신자를 `&&`로 빌리며 그 값을 인자로 넘기는 것(`x.absorb(x)`)은 이제 컴파일 오류다
  ('Cannot pass an exclusive borrow of `x` together with another argument that borrows `x`.'). `str`의 `app(&&x, x)`와
  같다. 전에는 인자가 복사본이었다.
- 원시 포인터 읽기: `Span.sort`의 비교 함수는 `buf[a]`(`Ptr[T]`)로 원소를 받는다. 원시 포인터로 읽은 값(`p.*`,
  `buf[i]`)은 복사 없이 빌려 준다(`sema_func.isRawPointerRead`). 포인터가 가리키는 메모리는 원래 프로그램이 지킨다.
  뒤 인자가 함수를 부르면 그 전에 복사해 쥔다(`two(p.*, replace(p))`). list · span의 인덱스는 내부에서 포인터를 거치지만
  빌림으로 검사되는 자리라 전처럼 복사한다. `Ptr[T]`의 인덱스는 코드를 돌리지 않는 내장 인덱스로 본다
  (`sema_move.builtinIndexType`).
- fiber · 스레드를 시작하는 core 함수의 인자 묶음 `FnTuple[Sig]`에 `sink`를 달았다. 호스트가 묶음을 새 스택으로
  memcpy하고 진입 함수가 소유하는데, `str`만 담은 묶음은 이제 빌려 주는 구조체이기 때문이다.
- MIR: raw 읽기로 마지막 `copy_str`이 사라진 함수(`find_slot`)도 별칭 접기를 하도록 `mir_pair`가 관리형 지역 변수의 비트
  사본이 있는 본문을 본다.
- 측정(Debug Trace `-stats`, 실행된 `copy_str` · `dtor_str` 합과 `nops`를 뺀 명령 수):

  | 벤치 | 복사 · 해제 전 | 후 | 명령 전 | 후 |
  | --- | --- | --- | --- | --- |
  | sort/records | 14,197,399 | 1,320,119 | 153.1M | 115.6M |
  | map/count | 7,222,870 | 7,100,110 | 242.4M | 242.4M |
  | text/lines, json/roundtrip | 그대로 | | 그대로 | |

  ReleaseSafe 중앙값(번갈아 9회): `sort/records` 11.43 → 9.35 ms(−18.2%), `map/count` −1.1%. `struct/particles`가
  3.20 → 3.47 ms였지만 바이트코드와 실행 명령 수가 같아 VM 바이너리의 배치에서 온 차이로 본다.
- 리뷰가 찾은 것: `meta.access(p, ...)`의 멤버 이동이 두 번 해제한 것, 원시 포인터 읽기가 뒤 인자의 쓰기보다 늦게 읽힌
  것, enum 필드의 `&&` 메서드 · `&&` 연산자 · `meta.access` 대입이 내부 오류가 된 것, 두 단계 아래 `@copy`를 놓친 것.
  커밋 뒤 보안 리뷰가 하나를 더 찾았다. 다른 인자의 묶음이 쥔 멤버 빌림(`vshow(View{p: &&x.name}, x)`)을 앞뒤 인자 검사가
  멤버 단위로 보지 않아 해제된 문자열을 읽었다(`sema_move.replacesLocal`). 같은 리뷰의 둘째 지적(`HashMap`의 `EQ` ·
  `sort`의 비교 함수가 받은 원소를 해제하는 재진입)은 런타임 빌림 검사가 맵 · 목록의 변경을 panic으로 막아 해당하지 않는다.
  시험: `src/test/memory/struct_param_lent.cy`. 지난 단계의 `str_param_lent.cy`, `fiber_cancel_lent_str.cy`는
  `src/behavior_test.zig`의 목록에 없어 돌지 않았다. 이번에 등록했다.
- 리뷰가 함께 찾은 기존 결함: 지역 변수나 매개변수의 멤버를 `move` 없이 `sink` 매개변수에 넘기면(`b := a; eats(b.name)`)
  두 번 해제한다. 이 단계 전부터 있었다. 고쳤다: `sink` 인자는 지역 변수 자체일 때만 옮기고, 다른 자리는
  `ownOrManageArg`가 복사한다(`sema_func.zig`, 시험 `memory/sink_place_copy.cy`).

## 결과 (2026-12-27, 옵션 · choice)

'권하는 것' 3의 나머지를 했다. 남은 것은 `^Dyn[T]`다.

- 규칙: 옵션은 payload가 `lentByCaller`일 때, choice는 관리형이고 모든 payload가 `Struct.lentPart`(관리형이면 빌려 주는
  타입, 아니면 훅이 없음)이며 `@copy` · `@deinit` · `NoCopy`가 없을 때다(`Choice.lent`, 타입마다 한 번 셈). 구조체도 필드를
  `lentPart`로 보므로 `?str`이나 그런 choice 필드를 가진 구조체도 빌려 준다. `runsHook`은 옵션 payload와 choice의 case로도
  내려간다.
- 바꾸는 매개변수: `rootedAt`이 `o.?`, `t.!pair`, `o?.`(`opt_chain_ref`), `meta.access_option_payload` ·
  `meta.access_choice_case`를 따라간다. `mayExBorrow`가 choice의 메서드와 옵션 payload · choice case의 타입을 본다. 필드 읽기도
  `&&` 수신자의 `@get`이면, 인덱스도 `&&` 수신자의 `@index_addr`이면 바꾸는 것으로 본다. 옵션 · choice payload에는 대입(`o.? =`,
  `t.!word =`)과 `|&&x|` 캡처가 원래 없어 경로가 적다.
- 안전망: `valueRoot`가 `unwrap_nz`와 `deref(unwrap_addr(address_of(x)))`를 따라간다. `address_of`의 검사를 `rootLocal`
  앞으로 옮겨, payload를 거친 `&&` 빌림(`t.!pair.bump()`)도 막는다.
- 기존 결함 둘을 막았다. payload의 멤버를 옮기면(`move t.!pair.a`, `move o.?.a`) 컴파일러가 panic했다. 이동 상태에 payload
  멤버의 칸이 없으므로 컴파일 오류로 한다. `meta.access_option_payload(o).a` 같은 자리를 옮겨도 panic이었고 이제 'Only a local
  variable or a member of one can be moved.'다.
- 측정: 네 벤치의 뜨거운 경로에 옵션 · choice 매개변수가 없어 실행된 `copy_str` · `dtor_str`와 명령 수가 그대로다. 이 단계는
  규칙을 타입 전반에 맞춘 것이다.
- 호스트: 트리 안의 `#[bind]` 가운데 관리형 옵션 · choice · 구조체를 값으로 받는 것은 없다(설정 구조체는 관리형이 아님).
  임베더의 계약은 `docs.md` C API 절에 적었다.
- 리뷰가 찾은 것: payload 타입의 `&&` `@get` · `@index_addr`를 놓쳐 두 번 해제한 것, 안전망이 payload를 거친 `&&` 빌림을 못
  본 것, `meta.access_option_payload` 뿌리. 시험: `src/test/memory/option_choice_param_lent.cy`,
  `move_payload_member_error.cy`.

## 관련

- `docs/specs/2026-12-25-perf-next-plan.md` 4.2절, 2단계 5번, 9절 3번
- `project_rc_pairs_across_calls.md`(호출 너머의 쌍, 런타임 표시), `project_eval_order.md`(N-211 ~ N-213)
- `project_generator_borrow_params.md`, `project_coroutines.md`(cancel pad), `project_last_use.md`(참조 매개변수의 암시적 move 제외)
- `docs/study/06-memory-ownership.md`(`^T` 지역 변수 +0)
