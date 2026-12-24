# `[&]T{...}` 리터럴을 지역에 넣을 때의 IR 순서

작성일 2026-11-04.

## 증상

`sp := [&]int{1, 2, 3}`이 컴파일 중 bc_gen `genAddressOf2`에서 "expected mapping to IR local `1`." panic으로 죽었다.
함수 안 지역 변수, `=` 대입, REPL 맨 표현식도 같은 경로다. `[]int{...}.span()` · `[3]int{...}[0..3]`은 정상이었다. 기존
테스트는 `[&]int{...}`를 `t.eq_span`의 인자(임시)나 오류 테스트에서만 써서 잡지 못했다.

## 원인

`semaInitLitTarget`은 `assign_to_local`일 때 Span 리터럴을 숨은 지역 변수 `_vec`(`[N]T`)에 넣고, 그 borrow로 Span을
만들며 `has_aux_local`을 켠다. `localDecl`은 자기 `declare_local` 문을 먼저 push한 뒤 우변을 sema하므로 `_vec`의
`declare_local`은 그 뒤에 온다.

`has_aux_local`이면 `var_start += 1`로 `_vec`를 문 끝 해제에서 뺀다. 그런데 이 값을 그대로 쓰는
`var_start == varStack.len` 비교로 "임시가 없다"고 보고, 우변을 자기 `declare_local`의 `init`에 넣었다. bc_gen은 `sp`의
declare를 먼저 생성하며, 아직 선언되지 않은 `_vec`의 주소를 잡으려다 죽는다.

## 결정

`localDecl` · `semaMainResultStmt`에서 `has_aux_local`이면 `init_after_aux`를 켜고, `declare_local`(init 없음) 뒤에
`set_local`로 넣는다. 임시가 있을 때 쓰던 기존 경로라 bc_gen 변경은 없다. `_vec`는 그대로 블록 끝까지 살아 `sp`가 빌린
버퍼가 유효하다. 테스트는 `src/test/types/Span.cy`(지역 변수 · 대입 · 함수 안 · str 원소 · slice)이고
`behavior_test.zig`에 등록했다.

## REPL(`persist_main`)

REPL 맨 위의 지역 변수에는 borrow를 담지 못하게 했다.

`sp := [&]int{1, 2, 3}`을 REPL 맨 위에서 선언하면 `sp`는 이월되지만, 숨은 `_vec`는 이름이 없어 track되지 않는다. 다음
eval에서 `sp.base`는 옛 스택 슬롯을 가리켜 쓰레기나 "Retaining untracked heap object"가 난다. `_vec`를 함께 이월하는
것도 생각했다. 그러나 이월된 borrow는 지금도 슬롯 배치가 같다는 우연(`r := &x` 뒤 다음 eval의 `r.*`)에 기대므로 그 위에
더 쌓지 않는다.

처음에는 `has_aux_local`인 선언 · 대입만 막았지만, 같은 세션에 이월된 borrow 자체가 깨지는 것을 확인했다. `x := 1` ·
`r := &x` 뒤 재귀로 스택을 키우는 eval(`depth(5000)`)을 하면 `growStackPrecise`가 스택을 새로 할당해, 다음 `r.*`가
해제된 메모리를 읽는다(36310383665086464 같은 값).

그래서 `localDecl`에서 `persist_main` · main proc · 블록 0이고 지역 변수의 타입이 `borrow_only`(`&T` · `[&]T` · borrow
필드가 있는 struct)면 컴파일 오류 "A top level variable of the REPL cannot keep a borrow for later inputs: `r` has the
borrow type `&int`. Declare it inside a block, or use an owned type."를 낸다.

- 중첩 블록 안의 지역 변수(`if` 안)는 이월되지 않으므로 허용한다.
- 맨 표현식 결과(`&x`)는 eval 직후 복사해 바로 보여 주므로 그대로다.
- 이월되는 지역 변수에 borrow 타입이 없으니 `=` 대입 쪽 검사는 필요 없다.

lib-test "persist_main keeps main locals across evals."에 오류 세 경우와 블록 안 허용 한 경우를 넣었다. docs.md REPL
절에도 적었다.

REPL 값 포매터(`debug.write_value`)는 `[&]T`를 `{base=, length=3}`로 보여 줬다(borrow 필드는 `else => {}`). 이제
`Span`(`base` · `length`) · `PtrSpan`(`ptr` · `length`)은 원소 목록으로 보여 주고, `&T` · `&&T`는 `^T`처럼 `&` 뒤에
가리키는 값을 붙여 보여 준다. lib-test "value_desc renders values from the type layout."에 `[&]int{7, 8}` · `&x`를
넣었다.

## 옛 MEMORY.md 요약 (2026-11-29 옮김)

`MEMORY.md`를 줄이면서 이 문서 본문에 없던 세부가 있어 그 항목을 그대로 옮겼다.

`sp := [&]int{1,2,3}`이 bc_gen "expected mapping to IR local" panic: `has_aux_local`(숨은 `_vec`)이면 `_vec` 선언이 뒤에
오므로 `declare_local` init 대신 `set_local`로(2026-11-04), 테스트 `types/Span.cy`. `persist_main` 맨 위 지역은 이월 시
값을 옮기므로 빌림 타입(`&T` · `[&]T`)이면 컴파일 오류(스택 재할당 뒤 `r.*`가 해제된 메모리를 읽는 것을 확인, 블록 안은
허용), REPL 포매터가 `[&]T` · `PtrSpan`을 원소로, `&T`를 `&값`으로 표시
