# Slice.append의 버퍼 공유와 누수

2026-11-01, `src/tools/bench.cy`를 고치다 발견했다. 지금 설계는 "결정 (2026-11-17)"이다. 크기 변경은 `&&Slice`를
제자리에서 바꾸는 메서드가 하고, 새 목록은 `-ed` 메서드가 만든다. 초기화된 원소 수는 버퍼에 둔다. 그 앞의 두 단계(11-01
· 11-16)는 "거쳐 온 단계"에 줄여 적었다.

## 처음 결함 (2026-11-01)

당시 `Slice.append`는 값을 돌려줬다. Debug CLI(Trace)에서 다음은 "unreleased refcount: 1"로 끝났다.

```
a := []str{'x'}
c := a.append('a' + 'b')
```

- 당시의 `Slice.clone_on_resize`는 버퍼가 유일 참조이고 용량이 남으면 새 버퍼 없이 `self.*`를 돌려줬다. 그래서 `a`(길이
  1)와 `c`(길이 2)가 같은 버퍼를 나눠 가졌다.
- `Slice.@deinit`은 버퍼가 유일 참조가 된 쪽에서 그 쪽의 `_len`까지만 해제했다. 짧은 `a`가 나중에 해제되면 `c`가 붙인
  원소가 남았다. `a = a.append(...)`처럼 수신자를 덮어쓰면 깨끗했고, 관리 대상이 아닌 `[]int`에서는 드러나지 않았다.

## 경위

- `clone_on_resize`의 유일 참조 빠른 경로, `Slice.@deinit`, 값을 돌려주는 `Slice.append`는 모두 upstream `b751ca6c`
  (2025-11-21, "[all] some updates")에서 한꺼번에 들어왔다. 코루틴 삭제와 같은 대형 커밋이라 설계 이유는 남아 있지 않다.
- 그 전(`c992b94e`, 2024-09)에는 `List.append(self, val) void`처럼 제자리에서 바꾸는 참조형 리스트였다. 별칭 문제가
  없었다.
- 이후 upstream 변경은 기계적이다. `ecb7df2c`(2025-12-12)가 append 연산자를 `<<`에서 `+`로 바꿨고(`res <<= x` →
  `res += x`), `e4804c08`(2025-12-12)이 `$`를 `self`로 바꿨다. upstream 마지막 커밋 `c853fcc2`(2025-12-21)까지 로직은
  같다.
- `<<` → `+` 변경은 위험을 키웠다. `c := a + b`는 새 값을 만드는 덧셈으로 읽혀 수신자를 남기는 코드를 부추긴다.
- 당시 문서와 테스트는 `arr = arr.append(x)`처럼 덮어쓰는 형태만 썼고, 수신자를 남기는 경우의 규칙은 어디에도 없었다.
  `Array[T]`는 `fn (&&Array[]) append(val T)`로 제자리에서 바꾸고, `Slice`는 값 의미(COW)를 맡는 구도로 보였다.

## 다른 언어 (2026-11-01 조사)

- Swift `Array`: 길이(count)가 값이 아니라 공유 버퍼 헤더(`_ArrayBody`)에 있고, 저장소 deinit은
  `deinitialize(count: countAndCapacity.count)`로 버퍼의 count만큼 해제한다. 그래서 한 버퍼를 길이가 다른 두 값이 나눠
  가질 수 없다(부분 보기는 범위를 따로 가진 `ArraySlice`). 변경은 `mutating`이라 변경되는 변수 자신의 유일성을 검사하고,
  `isUniquelyReferenced() && capacity >= minimumCapacity`일 때만 제자리에서 바꾼다. `+`처럼 값을 돌려주는 연산은 새
  배열을 만든다.
- Lean 4 · Koka(Perceus): `Array.push : Array α → α → Array α`는 함수형 시그니처지만 참조 카운트가 1이면 제자리에서
  바꾼다. 인자는 소유(owned)로 넘어가고, 호출 뒤에도 쓰이는 값이면 컴파일러가 호출 전에 카운트를 올려 복사가 일어난다.
  저자들은 빌린 참조는 RC = 1이어도 제자리 갱신이 안전하지 않다고 명시한다. 당시 `clone_on_resize`가 바로 빌린 `&Slice`
  수신자에서 `@isUniqueRef`를 보고 `self.*`를 돌려주는 경우였다.
- Go: `append`가 용량이 남으면 원래 배열을 공유하고 길이만 다른 헤더를 돌려준다(당시 Cyber와 같은 구조). GC라 누수는
  없고, 의미상 별칭(덮어쓰기)과 길이 밖 원소가 더 오래 살아남는 것이 문제가 됐다. Go 1.22는 `slices.Delete` 등이 길이
  밖으로 밀려난 원소를 0으로 지우게 바꿨다. 반환값을 버리고 원래 slice를 쓰는 것은 여전히 잘못된 사용으로 본다.
- Rust `Vec::push(&mut self)`: exclusive borrow로 제자리 변경만 한다. 별칭이 타입 수준에서 막힌다. Cyber의 `Array[T]`
  (`&&` 수신자)와 같은 자리다. 공유 + COW가 필요하면 소유한 `Rc`에 `Rc::make_mut`를 쓴다.
- Python `list`: `append`는 제자리에서 바꾸고 `a + b`는 항상 새 리스트를 만든다. 빠른 경로와 값 연산이 분리돼 있다.

정리하면 해제 정확성을 지키는 방법은 두 가지다. 길이를 버퍼 쪽에 두거나(Swift), 제자리 갱신을 소유한 값이나 변경되는
변수 자신에게만 허용한다(Lean · Koka · Swift `mutating`). 지금 설계는 둘 다 쓴다.

출처: Swift `stdlib/public/core/ArrayBody.swift` · `ContiguousArrayBuffer.swift`, Ullrich · de Moura "Counting Immutable
Beans"(IFL 2019) 및 Lean 발표 자료, Reinking 외 "Perceus"(PLDI 2021), Go Blog "Robust generic functions on
slices"(2024-02).

## 거쳐 온 단계

- 2026-11-01: 값을 돌려주는 구조는 두고, 버퍼에 초기화된 원소 수를 두어 해제 정확성만 버퍼에 맡겼다(Swift 방향). 이 원소
  수는 지금도 쓴다(아래 "버퍼의 원소 수").
  - 그래도 줄이는 연산 뒤 원래 slice를 읽으면 해제된 칸을 볼 수 있었다. 그래서 Go와 같은 "반환값을 받은 뒤 원래
    슬라이스는 쓰지 않는다" 규칙이 남았다.
  - 이때 `remove` · `insert`도 같은 빠른 경로를 써서, 원래 slice를 남기면 'Double free'였다.
  - `size_down`은 관리 원소에서 없는 메서드 `PtrSpan.destruct()`를 불러 `[]str.size_down`이 컴파일되지 않았다. 원소별
    `@destruct` 루프로 고쳤다.
- 2026-11-16: tars-agent 요청(`cyber-0.4.12-spike-defects.md` (a))에서 `remove` · `clear` · `size_down` · `insert`의
  같은 별칭이 메모리 안전을 깼다. 줄이는 연산은 공유 버퍼의 원소를 해제하지 않게, 가운데 변경은 항상 복사하게 바꾸고,
  결과를 버리는 꼴을 컴파일 오류로 막았다.
- 마지막 사용 분석으로 `xs = xs.remove(i)`를 제자리로 바꾸는 안(Lean · Koka)은 버렸다. 성능만 바꾸는 최적화라 의미
  문제를 풀지 않는다. move를 의미로 넣는 것은 뒤 줄 하나가 앞 줄의 동작을 바꾸는 원격 작용이라 사용자가 반대했다.
  2026-11-21에 의미를 바꾸지 않는 최적화로만 다시 넣었다(아래 "새 목록").

## 결정 (2026-11-17): 크기 변경은 `&&Slice` 제자리, 새 목록은 `-ed` 메서드

앞의 두 단계는 "값을 돌려주는 크기 변경 + 버퍼가 유일하면 제자리" 구조를 유지한 채 별칭의 해를 막았다. 그래도 세 번의
결함이 모두 이 구조에서 나왔다(누수 · 이중 해제 · 해제된 칸 읽기). "결과를 받는 변수에 다시 넣어라"는 규칙은 사용자(특히
LLM)가 자주 어겼다. tars-agent 요청(0.4.12, 0.4.13-DEV)이 모두 이 규칙을 어긴 코드였다. 사용자 결정으로 API를 둘로
나눴다.

- 제자리: `append`, `insert`, `remove`, `clear`, `size_down`, `size_up`, `pop`, `` `+=` ``는 `fn (&&Slice[]) ...`이다.
  `pop`은 꺼낸 원소를 `?T`로 돌려주고 나머지는 아무것도 돌려주지 않는다. Rust `Vec::push(&mut self)`, Swift `mutating`,
  Python `list.append`, Cyber `Array`와 같은 꼴이다.
- 새 목록: `appended`, `inserted`, `removed`, `` `+` ``는 `fn (&Slice[]) ... -> Self`이고 새 버퍼(`clone_copy`)에서
  시작한다. 이름은 Swift의 `sorted()` · `reversed()`처럼 과거분사로 정했다(사용자 결정 1). 결과와 수신자가 버퍼를 나누는
  일이 없다. 수신자가 이 블록의 지역 변수이고 뒤에서 쓰이지 않으면 복사 대신 그 버퍼를
  재사용한다(`sema_call.reuseSliceBuffer`, 2026-11-21, `project_last_use.md` "B 구현"). 뒤에서 쓰지 않는 지역 변수에만
  그렇게 하므로 의미는 바뀌지 않는다.
- 원소 쓰기(`xs[i] = v`, `sort`, `reverse`)는 복사하지 않는다(Go식, 사용자 결정 2: 성능 쪽). 버퍼를 나눈 값 모두에
  보인다.
- 크기를 바꾸는 제자리 연산은 버퍼가 유일하지 않으면 먼저 복사한다(`reserve_own`: `owns_room`이면 제자리, 아니면
  `clone_copy`). Swift `isUniquelyReferenced`와 같은 검사이고, 검사하는 대상은 변경되는 변수 자신이다. Lean · Koka
  저자가 말한 "빌린 수신자의 RC=1 제자리 갱신"의 위험이 `&&`로 없어진다. 끝이 아닌 `insert` · `remove`도 이 경로라,
  버퍼를 혼자 가지면 제자리에서 옮긴다.
- `size_down` · `clear`(그리고 마지막 원소의 `remove`)는 버퍼를 나눈 경우에도 복사하지 않고 길이만 줄인다(O(1)). 잘린
  원소는 다른 값을 위해 살아 있고, 버퍼의 원소 수가 그 수를 기억한다. 버퍼를 혼자 가지면 `drop_tail`이 바로 해제하고,
  나중에 혼자 갖고 커질 때도 `drop_tail`이 먼저 해제한다.
- `x op= y`는 왼쪽 타입에 `` `op=` `` 메서드가 있으면 그것을 부른다(`semaOpAssignMethod`). 없으면 전처럼 `x = x op y`다.
  `+`가 항상 복사하게 되어, 이 규칙이 없으면 `out += s` 루프가 O(n^2)가 된다. 왼쪽은 변수와 필드 경로(`xs`,
  `self.out`)만 본다. 타입을 보려고 한 번 분석한 뒤 일반 대입으로 돌아가도 부작용이 없는 꼴이기 때문이다. 참조(`^[]T`)는
  전의 안내 오류를 유지한다.
- 0.4.x 안의 깨지는 변경으로 넣었다(사용자 결정 3: 0.5를 첫 고정 의미 버전으로 두려고 그 전에 깨뜨린다). 잘못 쓴 꼴에는
  고칠 방법을 말하는 오류를 낸다.
  - 옛 꼴 `xs = xs.append(v)` · `ys := xs.append(v)`(`checkSliceInPlaceResult`). 예: '`append` changes `xs` in place and
    returns nothing. Write `xs.append(3)` as a statement, or `xs.appended(3)` for a new list that leaves `xs` as it
    was.'
  - 새 목록 메서드의 결과를 버리는 꼴(`checkDroppedSliceResult`). 제자리 메서드를 알려 준다. 예: '`appended` returns a
    new list and leaves `out` as it was. To change `out` in place, write `out.append(3)`.'
  - 세션 마지막 줄의 검사는 뺐다. `xs.append(4)`는 결과가 없는 문장이고, `xs.removed(0)`은 결과를 보여 준다.

### 버퍼의 원소 수

- Slice 버퍼(`RawBuffer[byte]`)의 데이터 앞 8바이트에 초기화된 원소 수(count)를 둔다. 원소는 그 뒤에서 시작한다.
  `length`는 이 8바이트를 포함한 바이트 수라 `@size`와 해제 크기는 그대로 맞는다. 버퍼를 나눈 slice는 길이가 달라도
  된다.
- 버퍼를 만드는 곳(core `new_slice_buffer`, Zig `heap.zig`의 `new_slice_buffer` · `init_slice_undef`,
  `SliceBufferElemsOffset = 8`)이 count를 쓴다. 길이를 늘리거나 옮기는 연산은 끝에서 count를 결과 길이로 맞춘다. 버퍼를
  혼자 가진 `Slice`는 부분 slice가 아니므로 `ptr`가 원소 시작이고, count는 함수 호출 없이
  `(as[Ptr[int]] self.ptr)[-1] = self._len`으로 쓴다.
- `Slice.@deinit`은 버퍼가 유일 참조일 때 자기 `_len`이 아니라 count만큼 해제한다.
- 성능(ReleaseFast, `src/tools/bench.cy` 50회 평균, 2026-11-01): count 기록을 `#if type.managed(T)`로 감싸 `[]int`
  append 200만 회는 361 → 358 ms로 차이가 없다. `[]str` append 100만 회는 386 → 400 ms(+3.6%)다. 처음 `sync_count()`
  메서드 호출로 쓴 버전은 `[]int`까지 +8.8%였다(인터프리터의 호출 비용).
- wasm32 사고(2026-11-01): `[-1]` 형태를 넣은 뒤 Latest Build의 `wasm32-wasi` 잡이 `core/Slice.cy`에서 "remap of invalid
  memory ... canary"로 죽었다(run 41253320696).
  - 음수 인덱스를 의심해 `(as[int] ptr) - 8`로 바꾸자(`718b4d7`) 통과했지만 진단이 틀렸다.
  - 진짜 원인은 `ByteCodeBuffer.setOpArgU48`이 `*u48`(저장 크기 8바이트)로 6바이트 피연산자를 쓰는 버그였다. `call`
    명령이 `ops` 버퍼 용량 끝에 걸리면 allocator footer를 2바이트 덮었다(`c4e443e`, `project_zig_017_upgrade.md`). 코드
    배치에 따라 드러나므로 `core.cy`를 조금 바꾼 것만으로 증상이 사라졌던 것이다.
  - 원래 커밋 `8eb4a90`에서 재현하고 `setOpArgU48` 한 줄로 고쳐지는 것을 확인한 뒤 `[-1]` 형태로 되돌렸다(wasm32
    ReleaseSafe · ReleaseFast의 lib · cli · trace · behavior 테스트 통과).

### 전역 (2026-11-17 사용자 결정): take-and-restore

전역 변수는 `&&`로 빌릴 수 없다(`sema_borrow.sema_ex_borrow2`). 함수가 같은 전역 변수를 이름으로 읽을 수 있기 때문이다.
그래서 메서드를 부르는 동안 값을 숨은 지역 변수로 꺼냈다가(take) 되돌린다(restore). 다음 두 조건이 맞을 때 그렇게 한다.

- 메서드 호출의 수신자가 지역 변수에 뿌리를 두지 않는 자리다(전역 변수, 전역 변수의 필드, 포인터가 가리키는 값).
- 타입에 빈 값이 있다(`@init_sequence`: `Slice`, `Array`).

순서는 이렇다. 그 자리의 주소를 숨은 지역 변수에 한 번 담는다(`_place`). 값을 복사 없이 다른 숨은 지역 변수(`_global`)로
옮기고 자리에는 빈 값을 둔다. 그 숨은 지역 변수를 `&&`로 빌려 메서드를 부른다. 호출 직후 결과를 숨은 지역 변수에 담고,
자리의 빈 값을 해제하고, 값을 되돌린다(`sema_move.takeGlobal` · `restoreGlobal`, `sema_call.semaCallFuncSymRec`가 수신자
노드를 `Chunk.global_take_rec`로 알려 준다). 되돌리기는 문장 끝이 아니라 호출 직후다. 문장 끝이면 `while g.pop() |w|:`의
본문이 빈 목록을 보고, 다음 조건 평가가 빈 목록에서 다시 꺼낸다.

- 인자: 값은 인자 뒤에 꺼낸다. 수신자를 맞출 때는 `_global`에 빈 값만 두고, 인자를 다 맞춘 뒤
  `sema_move.finishGlobalTake`가 자리의 값과 바꾼다. 그 문장을 넣을 때 대기 중인 인자가 `_seq` 지역 변수로 먼저
  평가된다(`seqFlush`). 그래서 `g.append(g.len())`, `g.append(next())`, `g += f()!`가 모두 맞게 돈다. 처음(2026-11-18
  코드 리뷰 전)에는 수신자를 맞출 때 바로 꺼냈다. 그때는 인자가 빈 목록을 보거나, 인자가 `!`로 빠져나가 전역 변수가 빈
  목록으로 남았다(값 유실).
- 지역 변수에 담을 수 없는 인자(borrow, 자리)는 호출 안에서 평가된다. 그런 인자가 꺼낸 자리를 읽으면 컴파일 오류다
  (`mentionsPlace`). 이 검사는 수신자의 경로 `st.xs`와 인자 소스의 이름 사슬을 비교한다.
  - 다른 필드 `st.ys`는 통과하고, 부모 `st`와 부모의 메서드 `st.view()`는 오류다.
  - 문자열 리터럴은 건너뛰고 `%{...}` 보간은 본다.
  - 지역 변수 · 상수 · 지역 변수의 일부인 인자는 IR로 알아보고 검사하지 않는다(`argReadsNoGlobal`).
- overload 후보가 맞지 않으면 그 시도의 지역 변수와 문장이 버려진다(`sema_func.matchRtOverload`). 꺼낸
  상태(`Chunk.global_take`)도 같이 되돌려야 다음 후보가 다시 꺼낸다. 되돌리지 않았을 때는 `g.append(h)`(목록을 받는
  overload)가 컴파일되지 않았다.
- `finishGlobalTake`가 불리지 않는 호출 경로가 생기면 `restoreGlobal`이 'This call cannot change a global in place.
  Change a local and assign it to the global.'로 막는다. 빈 값에 메서드가 돌고 진짜 값이 해제되는 것을 막는 안전망이다.
- 메서드 본문이 이름으로 전역 변수를 읽으면 빈 목록을 본다. `Slice` · `Array`의 메서드는 읽지 않는다. 남은 것은 원소
  타입의 `@deinit`이 그 전역 변수를 읽는 경우다(매뉴얼 "Changing a global slice in place."에 적음). Rust의
  `std::mem::take` 뒤 되돌리기와 같은 꼴이다.
- 2026-12-23(finding N-149): 메서드가 부르는 훅(`hash`, `==`, `@deinit`)이 꺼낸 자리를 바꾸면 되돌릴 때 그 변경이
  사라졌다.
  - 호출이 스크립트를 돌릴 수 있으면(`sema_alias.takenMayChange`) 자리를 공유로 표시해(`markTaken`) 바꾸는 순간
    panic한다. 읽기는 전처럼 빈 값을 본다.
  - `G[k]`처럼 다른 값의 메모리에 있는 자리는 표시하지 않는다. 표시하면 `G` 전체가 묶이는데, `G`를 바꾸는 것은 허용된
    일이다. 대신 호출 뒤 그 자리의 `len()` · `size()`가 0인지 본다(`checkTakenEmpty`). 빈 값을 대입한 것(`G[k] = {}`)은
    알아내지 못한다.
  - 테스트는 `memory/global_take_*`이다.
- 빈 값이 없는 타입의 전역 변수는 전처럼 'Cannot take an exclusive borrow. Consider wrapping type in `Ex`.' 오류다.
  2026-12-01에 둘로 갈랐다. 사용자가 고른 안이다(문구만 고치는 안, take를 비트 복사로 넓히는 안과 비교).
  - 관리 값이 없는 타입(`int`, 숫자만 가진 struct)은 take 없이 `&&`로 빌려준다. 전역 변수는 프로그램 끝까지 살고, 대입이
    해제할 것이 없어서 이름으로 닿아도 borrow가 매달리지 않는다(C와 같은 의미). 전역 변수 안에 저장된 필드와 `[N]T`
    원소까지이고, 포인터 · borrow · 참조 · 목록 버퍼를 거친 자리(`&&gs[0]`)는 아니다(`sema_borrow.globalPlaceRoot`).
  - 관리 값을 가진 타입은 이유와 복사-대입 우회법을 말하는 문구로 바꿨다.
- 처음(같은 날)에는 전역 변수의 `g += v`를 `g = g + v`(복사)로 되돌리고 `g.append(v)`를 오류로 두었다. 전에는
  `g = g.append(v)`가 버퍼를 다시 써서 빨랐으니 성능 후퇴였고, 사용자가 take-and-restore를 택했다.

### 함께 드러난 결함과 구현 위치

- `self.* = res`(관리 대상 지역 변수를 포인터 · borrow로 대입)가 복사 없이 넣어 이중 해제였다(F-161, 기존 결함).
  `&&T`로의 `.deref` 대입도 막혀 있었다.
- 구현: `src/builtins/core.cy`의 `new_slice_buffer` · `slice_buffer_count` · `slice_buffer_elems` · `owns_buffer` ·
  `owns_room` · `drop_tail` · `reserve_own` · `clone_copy`와 각 메서드, `src/sema_call.zig`의 `semaOpAssignMethod` ·
  `checkSliceInPlaceResult` · `checkDroppedSliceResult` · `reuseSliceBuffer`, `src/sema_move.zig`의 전역 take 함수들.
- 테스트 `memory/slice_shared_buffer.cy`(수신자를 남긴 채 크기 변경, 버퍼 재사용, 부분 slice),
  `core/Slice_resize_receiver.cy`, `memory/slice_reuse_last_use.cy`, 오류 테스트 `core/Slice_append_assign_error.cy` ·
  `Slice_append_decl_error.cy` · `Slice_appended_unused_error.cy` · `Slice_removed_discard_error.cy`.

## 결정 4 (2026-11-27): `[]T` 복사는 Go 꼴 공유를 유지한다

`[]T` 매개변수 · 복사는 크기가 바뀌기 전까지 원소를 호출한 쪽과 공유한다. 그래서 매개변수의 제자리 쓰기(`xs[0] = 9`,
`xs.sort(...)`)가 호출한 쪽에 보인다. 값 의미로 바꿀지 물었고 사용자가 유지를 골랐다("agree with like go doing").

- 이유는 성능이다. 넘기기 · 복사는 헤더와 참조 카운트뿐이라 O(1)이고 할당이 없다. 값 의미는 넘길 때마다 O(n) 복사이고,
  copy-on-write는 원소 쓰기마다 참조 카운트 검사가 붙는다.
- 대가는 크기 변경 전후로 공유가 갈리는 놀라움이다(Go와 같다). 다음이 이를 줄인다. 매뉴얼 Slices "Passing a slice to a
  function."에 적었다.
  - 바꾸려는 매개변수는 `&&[]T`로 받는다.
  - 상수는 slice가 될 수 없다(`project_const_aggregates.md`).
  - span `[&]T`를 거친 관리형 쓰기는 오류다(F-221).
