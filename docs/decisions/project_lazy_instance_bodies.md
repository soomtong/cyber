# 템플릿 인스턴스 본문도 닿을 때만 검사하고 생성하기 (성능 계획 3단계)

작성일 2026-12-27. 기준 HEAD `c5c2d73f`.

상태: 구현(2026-12-27). 사용자가 '권하는 것'과 '정할 것'의 안 B(편집기 판정도 실행과 맞춤)를 골랐다. 결과는 '한 것'.

## 배경

`project_lazy_hook_bodies.md`의 두 변경(`@` 함수, trait 구현)으로 계획 3단계의 목표 3은 닿았다. 0.5.17보다 시작 CPU
시간이 `table_convert` −12.4%, `word_count` −11.8%, `fmt` −13.1%다. `compiler.needsBody`에 남은 예외는 하나다.

```zig
// Made for a use: an instance of a function template, or a method of an instance of a type template. ...
return ownerInstance(func) != null;
```

지연 청크(core · std)에 선언된 템플릿의 인스턴스는 쓰이지 않아도 본문을 검사하고 만든다. 사용자 소스의 템플릿은 원래
모두 검사하므로 이 규칙과 상관없다. `print(1)`이 만드는 함수 35개 가운데 19개가 이 규칙 때문이다. `[]int.span` 등
`AsSpan` 구현 11개, `Array[byte].@slice` 셋, `int.ugt`, `Ptr[byte].+`, `panic_oob`이 그렇다.

## 규칙이 지키는 것

규칙 위의 주석과 코드에서 찾은 근거는 둘이다.

1. 런타임이 타입으로 찾는 함수. `core.zig`의 `getDeinitObject`가 `type_.deinit_obj`를 `genSymMap`에서 꺼낸다(박스 해제
   `@destructBox`, 캡처한 클로저 해제). `sema.getDeinitObjFunc`가 펼친 `@deinitObject[T]` 인스턴스다. 이것을 부르는 sema
   경로 가운데 IR로 이름을 남기지 않는 곳이 셋이다: `sema_lit.zig`의 `^T` → `^Dyn[T]`, `sema_move.zig`의
   `semaLiftToObject`, `sema_local.zig`의 클로저 캡처 복사. `getTypeDtor`(`type_.dtor`)도 같은 구조지만 `core.cy`에 선언만
   있고 쓰는 곳이 없다. `type_.dtor`가 없으면 panic 없이 null을 돌려주는 조용한 길이므로 함께 닿게 한다.
2. 실패한 컴파일의 carry. 주석은 "실패한 컴파일이 인스턴스의 본문을 함께 carry하고 함께 검사하거나 버린다
   (`semaCarriedFuncs`)"고 적는다. 그러나 `carryFunc`는 실패한 컴파일의 새 청크에 든 함수를 닿았는지와 상관없이 carry하고,
   `semaCarriedFuncs`는 `needsBody`를 보지 않고 carry된 본문을 모두 검사한다. 규칙을 빼도 실패 직후의 컴파일은 지금처럼 다
   검사한다. 비용만 들고 정확성은 그대로다.
   - 인스턴스는 그것을 펼친 청크의 `funcs`에 놓인다(`module.zig`, `sema_resolve.zig`). 실패한 컴파일이면 그 새 청크라
     `carryFailedCompile`이 줍는다. core · std 템플릿의 인스턴스는 `decl.src()`가 옛 청크라 `carryFunc`를 통과한다.
   - 다만 규칙을 빼면 "어떤 `T`로는 컴파일되지 않는 메서드"를 가진 인스턴스가 처음으로 성공한 컴파일에 남을 수 있다. 그 뒤
     실패한 컴파일이 그것을 carry하면 `semaCarriedFuncs`에서 실패해 `body_failed`가 되고 패스를 다시 돈다. trait 구현이면
     `hasFailedImpl`이 인스턴스 타입을 버린다. 실행은 맞지만 실패한 eval마다 드는 비용이다.

## 실험 (되돌림)

`needsBody`가 `false`를 돌려주게 했다(규칙 삭제).

- 그것만으로는 `task test`에서 behavior 4건(클로저 캡처 `memory/str_param_lent.cy` 등, `@deinitObject[Func[...]]`),
  cli 1건(`docs/agent-recipes.md` 예제의 `Span.sort_by_key`), lib 2건이 실패했다. 모두 'No code was generated for
  deinitObject.' 류다. 앞 커밋의 `static_pc` 검사가 조용히 틀리는 대신 멈추게 했다.
- `getDtorFunc` · `getDeinitObjFunc`가 돌려줄 때마다 `c.ir.reach(func)`를 부르게 하자 `task test` 전부 통과했다(behavior
  534 × 4, cli 223 · 43 · 84, lib).
- 함수 수: `print(1)` 35 → 16, `word_count` 333 → 260.
- 시작 CPU 시간(ReleaseSafe, HEAD와 번갈아 hyperfine 10회 × 4):

  | 대상 | 변화 |
  | --- | --- |
  | `word_count` | −5.3% |
  | `fmt` | −3.8% |
  | `table_convert` | −3.8% |
  | `print(1)` | −4.1% |
  | `use os` + `print(1)` | −7.4% |

- 바이트코드(시험과 예제 2287개, 사라진 함수와 타입 id를 빼고 대조): 46개 파일에서 남은 함수가 달랐다. 모두 `str`의
  intrinsic이 빠진 것이다.
  - `@destruct[[1]str]` 같은 함수가 원소마다 `dtor_str` 명령 대신 `@destruct[str]`의 본문을 인라인했다.
  - 원인: `bc_emit.prepareAll`은 `str_t.dtor` · `str_t.copy_ctor`가 있을 때만 intrinsic을 붙인다. 그 필드는
    `getDtorFunc(str)` · `getCopyFunc(str)`가 채운다. 지금은 바로 검사되는 core 인스턴스 본문 어딘가가 그것을 불렀다.
    지연하면 `@destruct(T, ptr)`처럼 템플릿을 직접 부르는 길만 남아, 같은 인스턴스가 펼쳐져도 필드가 비어 있다.
  - 호출 지점의 `str` 해제는 해제 문장에서 바로 `dtor_str`이 되므로 그대로다. 다른 해제 안에서 부르는 곳만 느려진다.

## 권하는 것

1. 인스턴스 규칙을 지운다. `needsBody`는 닿음 · 오류 복구 · 지연이 아닌 소스만 본다.
2. 런타임이 타입으로 찾는 두 함수는 돌려줄 때마다 닿게 한다(`getDtorFunc`, `getDeinitObjFunc`). 캐시 적중 경로(`orelse`
   바깥)에서도 닿게 해야 한다. 실패한 컴파일 뒤에 필드는 남고 `reached`만 되돌려지기 때문이다. 같은 컴파일에서 sema가 끝난
   뒤에 펼치는 곳(`bc_emit.prepareAll`)은 getter 대신 `expandFuncTemplate`을 직접 써 닿게 하지 않는다.
3. `str`의 intrinsic을 필드가 아니라 인스턴스에 붙인다. `prepareAll`에서 `@destruct[str]` · `@copy[str]`을 템플릿에서
   얻어(없으면 펼치되 닿게 하지 않음, `getEqFunc(str)`가 이미 그렇다) intrinsic을 붙이고 필드도 채운다. `copy_user` 조건은
   그대로 둔다. 매 컴파일 템플릿에서 얻으므로, 실패한 컴파일이 인스턴스를 `failed`로 만들어 필드가 낡는 경우도 함께 고쳐진다.
   확인은 바이트코드 대조에서 바뀐 함수가 0이 되는 것이다.
4. 닿았는데 `body_failed`인 함수를 다시 검사한다. 지금 `semaReachedFuncs`는 그런 함수를 조용히 건너뛰고, 다시 검사하는 것은
   `sema_call.checkCallee`를 거치는 호출뿐이다. 호출이 아닌 닿음(`reachImpl`, `.release`의 `deinit_obj`, 위 2의 getter)으로
   닿으면 컴파일은 통과하고 실행 중에 trait 칸의 panic이나 'No code was generated ...'로 멈춘다. hook 쪽은 지금도 있는
   구멍이고, trait 구현 쪽은 이 변경이 연다(값이 살아 있는 옛 인스턴스 타입의 메서드가 처음 검사되다 실패할 수 있다).
   `checking_carried`가 아니면 `recheck_funcs`처럼 다시 검사해 오류를 보고한다.
5. 주석과 문서를 고친다. `needsBody`, `semaReachedFuncs`("A new chunk also gets the template instances ... which the
   runtime finds by the type", "A body declared in a chunk of an earlier compile": 새 청크의 `funcs`에 있으면서 `decl.src()`가
   옛 청크인 인스턴스도 둘째 루프에서 옛 함수로 다뤄진다), `semaChunkFuncs` · `semaLateBody`의 errdefer 주석, `sym.zig`의
   `FuncInfo.reached`, `types.Impl.as_object`, `bc_emit.zig`의 "Made by the first body that destroys a `str`",
   `lib_test/session.zig`, `cyber.h`의 `cl_mod_lazy_bodies`, `project_lazy_hook_bodies.md`의 "인스턴스 규칙이 해제 hook을
   지킨다", `docs.md` 'Checking bodies on use.'의 "The instances of templates are checked when they are made.", 그리고
   `docs/releases/unreleased.md` · `docs/agent-guide.md` · tars-agent 프롬프트.
6. 표준 모듈 시험의 범위를 넓힌다. "Every body of the standard modules compiles."(`src/cli.zig`)는 `use <모듈>`과 `_ = 1`만
   컴파일하므로 core · std 본문이 스스로 펼치는 인스턴스만 검사한다. 지금은 아무 시험이 `Map[str, int]`를 쓰면 그 인스턴스의
   모든 메서드가 검사되지만, 규칙을 빼면 부르지 않는 메서드는 어떤 인자로도 검사되지 않는다. 대표 인스턴스(`Map[str, int]`,
   `[]str`, `Array[...]`, 옵션 · 결과, 사용자 구조체 인자)를 오류 복구로 펼치는 소스를 같은 시험에 더한다.

## 정할 것: `cyber check` · LSP와 실행의 판정

오류 복구 모드(`cyber check`, LSP)는 `needsBody`가 언제나 true다. 규칙을 빼면 닿지 않는 인스턴스 메서드에 `T`에 따른
오류가 있을 때, 실행(`cyber run`)은 통과하고 `cyber check`와 LSP는 core 소스 위치에 오류를 낸다. 지금은 둘 다 오류다.

- 안 A: 그대로 둔다. 편집기는 더 엄격하다. 쓰지 않는 메서드의 오류를 미리 알려 주지만, 실행되는 프로그램을 오류로 표시한다.
- 안 B(권함): 오류 복구에서도 지연 청크의 템플릿 인스턴스는 닿을 때만 검사한다. 판정이 실행과 같다. 지연 청크에 선언된
  인스턴스가 아닌 본문은 지금처럼 모두 검사하므로 표준 모듈 자체의 오류는 계속 보인다(위 6의 시험이 대표 인스턴스를 지킨다).

## 바뀌는 것 (사용자에게 보이는 것)

구현하며 고친 이해: 타입 템플릿 인스턴스의 메서드는 원래 찾을 때 만들어진다(`getResolvedSym`). 그래서 이 규칙이 바로 검사하던
것은 만들어졌지만 부르지 않은 것, 곧 찾은 메서드와 한 이름의 다른 오버로드(한 이름을 찾으면 묶음 전체가 생긴다)와 trait 구현
메서드(타입을 풀 때 만든다)다. 아래 "메서드 본문 오류"는 그 범위다. 함수 템플릿 인스턴스는 호출할 때 만들어지므로 거의 언제나
닿는다.

- core · std 템플릿 인스턴스의 메서드 본문 오류, 그리고 함수 템플릿 인스턴스(`sort[T]` 등)의 본문 오류는 그것에 닿을 때만
  보고된다. C++의 멤버 함수 인스턴스화와 같다. 예를
  들어 어떤 `T`로는 컴파일되지 않는 `Map[K, V]`의 메서드가 있어도 그 메서드를 부르지 않으면 오류가 없다. 타입 몸의
  `#if ... meta.error(...)`처럼 타입을 풀 때 하는 검사는 그대로 바로 보인다.
  - 지금 시험에는 이 차이에 기대는 것이 없었다(위 실험에서 `_error` 시험 모두 통과).
  - 오류 복구(LSP, `cyber check`)의 판정은 '정할 것'에 따른다.
  - 비대칭: 성공한 컴파일 뒤에는 닿은 인스턴스 본문만 검사되고, 실패한 컴파일 뒤의 첫 컴파일은 carry된 것을 모두 검사한다.
- C API: `cl_mod_lazy_bodies`로 불러온 모듈의 템플릿 인스턴스도 지연된다.

## 위험

- IR 없이 인스턴스를 쓰는 길을 놓치면 실행 중에 멈춘다. 'Internal error: no code was generated for ...'(relocation),
  'No code was generated for ...'(타입으로 찾기), trait 칸의 panic이 그 결함을 드러낸다. 위 실험에서 걸린 것은 타입으로
  찾는 함수뿐이었다. 조용히 틀리는 길은 `getTypeDtor`의 null 경로(쓰는 곳 없음, 권하는 것 2)와 `body_failed` 건너뜀(권하는
  것 4)이다.
- intrinsic처럼 "어느 본문이 sema 중에 무엇을 펼쳤다"에 기대는 곳이 더 있을 수 있다. 바이트코드 대조가 찾는다(바뀐 함수 0).
- 인라인 판단이 본문을 검사한 차례에 따라 달라진다(`c5c2d73f`의 `http.cy` `@destruct[[]int]`). 실행 시간 벤치
  (`task bench:compare`)로 확인한다.
- 실패한 컴파일 뒤의 첫 컴파일은 carry된 인스턴스 본문을 모두 검사한다. 지금과 같지만, 이 비용을 줄이려면 닿은 것만
  carry하도록 `carryFunc`를 바꿔야 한다. 이번에는 하지 않는다.

## 확인할 것

- `task test`, `task verify`, 바이트코드 대조(바뀐 함수 0), `task bench:compare`.
- 세션 시험: 앞 eval이 펼치기만 하고 부르지 않은 인스턴스 메서드를 뒤 eval이 처음 부르는 경우, 그 인스턴스 타입을 뒤
  eval이 처음 trait 객체로 쓰는 경우(`AsSpan` 등), main이 아닌 새 모듈 청크가 펼친 인스턴스, 실패한 eval 뒤에 그런 것,
  trait 객체를 만들다 인스턴스 본문 오류로 실패한 뒤 같은 eval을 다시 하는 것(권하는 것 4).
- 오류 복구 시험: 권하는 것 6과, '정할 것'에서 고른 판정.
- 측정: 3단계의 다섯 대상.

## 한 것 (2026-12-27)

- `needsBody`: 인스턴스는 `check_all_instances`일 때만 바로, 오류 복구는 인스턴스가 아닌 본문만 바로 검사한다(안 B).
  `semaChunkFuncsRecover`도 `needsBody`를 본다.
- `sema.getDtorFunc` · `getDeinitObjFunc`는 돌려줄 때마다 닿게 한다(캐시 적중 포함).
- `bc_emit.prepareAll`: `@destruct[str]` · `@copy[str]`을 템플릿에서 얻어(닿게 하지 않음) intrinsic을 붙이고 필드를 채운다.
- `semaReachedFuncs`: 닿았는데 `body_failed`인 함수를 `recheck_funcs`로 다시 검사한다. `bc_emit.finishAll`은
  `recheck_funcs`의 메서드도 그 타입의 vtable을 다시 채운다. 이 처리를 빼면 아래 세션 시험의 두 번째 실패 eval이 컴파일을
  통과하고 실행 중 panic(코드 3)한다.
- C API `cl_vm_set_check_instances`(`Compiler.check_all_instances`): 인스턴스에 만들어진 함수를 바로 검사한다(예전 동작).
  메서드는 찾을 때 만들어지므로 아무도 찾지 않는 메서드는 이것으로도 검사되지 않는다(예전에도 그랬다). 모든 메서드를 강제로
  펼치면 `with` 제약이 맞지 않는 메서드까지 오류가 되므로 하지 않았다.
  cli 시험 "Every body of the standard modules compiles."가 대표 인스턴스(`Map[str, int]`, `Map[int, Pt]`, `Set[str]`,
  `^ArrayStore[...]`, `[]str` · `[]Pt` · `[]int` · `[]byte`, `Array[int]` · `Array[str]`, 옵션, 결과)를 이것으로 검사한다.
- 시험:
  - `lib_test/compile.zig` "An instance of a template of a lazy module is checked when it is reached, also with error
    recovery.": 지연 모듈의 `Box[str].get(int)`이 컴파일되지 않아도 `get()`만 부르면 실행과 오류 복구가 모두 성공하고,
    `get(1)`을 부르면 둘 다 같은 오류다. `cl_vm_set_check_instances`를 켜면 오류다. HEAD에서는 첫 단언부터 실패한다.
  - `lib_test/session.zig` "A later eval of a session can first reach the methods of an instance that an earlier eval
    made.": 앞 eval이 만든 인스턴스의 메서드를 뒤 eval이 처음 부르고, 처음 trait 객체로 쓴다(모듈 청크와 main 청크).
    본문 오류로 실패한 eval을 두 번 해도 두 번 다 같은 컴파일 오류다.
- `semaCarriedFuncs`: carry된 본문이 검사되며 닿은 것 가운데 버려진 본문(`body_failed`)의 닿음 표시를 끝에 거둔다. 그러지
  않으면 위 재검사가 그것을 이 소스의 오류로 보고했다(세션 시험 "A template instance that a failed compile left behind and
  that does not compile fails no later compile." 등 둘이 잡았다).
- 리뷰(Fable)로 더 고친 것:
  - `semaCarriedFuncs`: carry된 본문이 닿게 한 옛 청크의 인스턴스 본문(앞선 성공 컴파일이 만들고 검사하지 않은 것)도
    carry 검사 안에서 검사하고, 실패하면 carry된 본문처럼 버린다(`nextOldInstanceBody`). 성공한 것은 `main`과 함께 코드를
    만든다(`carry_funcs` · `late_old_funcs`). 되돌린 pass가 닿게 한 것은 pass를 다시 시작할 때 닿음 표시를 거둔다. 전에는
    그 본문의 오류가 무관한 다음 eval의 오류로 보고됐다. 세션 시험 "An instance body that only a dropped carried body
    reaches fails no later compile."(고침을 끄면 실패).
  - `sema_call.checkCallee`: 오류 복구여도 앞선 컴파일에서 실패한 본문을 부르면 본문을 다시 검사해 실제 오류를 보고한다.
    전에는 두 번째부터 'The template could not be expanded with these arguments because of an earlier error.'였고, 호출이
    아닌 닿음(재검사)과 어긋났다. 다른 오류가 있으면 이 본문은 그것을 고친 뒤에 검사된다(`semaReachedFuncs`가 그렇다).
    LSP는 검사마다 VM을 reset하므로 세션에서만 드러난다. 세션 시험 "Error recovery reports the error of a body that failed
    in an earlier eval of a session again."(고침을 끄면 실패).
  - 후속 리뷰: carry된 인스턴스 본문이 버려진 본문에 호출이 아닌 길(trait 객체, 타입으로 찾는 소멸자)로 닿으면 그 본문도
    실패로 버린다(`reachesDropped`, 호출은 `checkCallee`가 막는다). 전에는 통과해 코드를 얻었고, 그것을 부르는 eval이
    'Internal error: a trait method was called whose code was not generated.'로 panic했다. 세션 시험 "A carried body that
    makes a trait object of a type with a dropped method is dropped."(고침을 끄면 실패). carry 검사가 오류로 나가면
    `old_checked`의 `emitted`를 되돌린다.
  - 남긴 한계: carry된 본문이 검사되지 않은 지연 모듈의 일반 함수(인스턴스가 아닌 것)를 거쳐 실패하는 인스턴스 본문에
    닿으면, 그 일반 함수는 소스와 함께 검사되므로 오류가 소스의 것으로 보고되고 carry가 풀리지 않는다. 그 일반 함수는 어떤
    프로그램에서도 컴파일되지 않으므로 깨진 지연 모듈에서만 생긴다. 표준 모듈은 "Every body of the standard modules
    compiles."가 막는다.
  - `core.getTypeDtor` · `getDeinitObject`: 코드가 없는 함수를 `genSymMap.get(..).?`로 풀지 않고 panic 문구로 끝낸다.
    `str_t.dtor`가 닿지 않아도 채워지게 됐기 때문이다(지금 `@getTypeDtor`를 부르는 곳은 없다).
- 바이트코드: 시험과 예제 2287개 가운데 45개에서 `@destruct[str]` · `@copy[str]` 함수 자신의 본문만 달랐다. 그 안의
  `@destruct[?^StrBuffer]`를 전에는 인라인했고 이제 부른다. 이 함수에 대한 호출은 intrinsic 명령이 되므로 본문은 거의 실행되지
  않는다. 호출 쪽(`@destruct[[1]str]` 등)의 `dtor_str`은 권하는 것 3으로 그대로다.
- 측정(ReleaseSafe, 이 변경만): `word_count` −4.9%, `fmt` −4.2%, `table_convert` −3.1%, `print(1)` −3.5%, `use os` +
  `print(1)` −6.5%. 3단계 기준선(`62a705e8`)에서 `table_convert` −14.5%, `word_count` −15.5%, `fmt` −16.3%, `print(1)`
  −27.8%, `use os` + `print(1)` −34.6%. 실행 벤치(`src/test/bench` 20개)는 명령 수가 모두 줄고(컴파일 몫) CPU 시간은 잡음
  범위(±2.5%)다.

## 관련

- `project_lazy_hook_bodies.md`: `@` 함수와 trait 구현의 지연(앞 단계)
- `project_startup_compile_cost.md`: 본문 지연 장치(0.5.10)
- `docs/specs/2026-12-25-perf-next-plan.md` 3단계
