# 빌림 모델: 지역에 저장된 빌림을 세고, 그 지역의 마지막 사용 뒤에 풀린다 (2026-11-08)

상태: 구현됨(`77d3e881`). 발견 이슈 F-25(옛 06장 §7.1의 1 · 2 · 3번).

## 배경

sema의 borrow 검사는 세 조각으로 나뉘어 있었고, 서로 맞물리지 않았다.

- `semaBorrow`(명시적 `&x`)는 부모 지역 변수의 `active_borrows`를 올리기만 한다. 내리는 곳은 `popLocals2`의
  `Local.parent_local`인데, 이 필드는 `cy.NullId`로 초기화될 뿐 대입되지 않아 죽은 코드였다. 그래서 `peek(&a)`처럼 호출
  인자로 잠깐 빌려도 그 함수 안에서 `a`는 영원히 "빌림 중"이었다. 뒤의 `a.append(4)`는 'Expected exclusive access.'로
  거부됐다(bb1 · bb3).
- `sema_ex_borrow2`(`&&x`와 `&&self` 수신자)는 `active_borrows > 0`만 보고 아무것도 기록하지 않는다. 그래서 다음 세
  가지가 통과한다.
  - `&&`를 먼저 쥐고 `&`를 나중에 만드는 코드(`ex := &&a; r := &a[0]; ex.append(..)`). 재할당되기 전의 버퍼를 가리키는
    `r`이 남는다(b7).
  - 한 호출에 둘을 함께 넘기는 `grow(&&a, &a[0])`. 반대 순서인 `append_to(&a[2], &&a)`만 거부된다(b9 · b4).
  - `&&`를 둘 쥐는 코드.
- 수신자 `&self`의 암시적 borrow(`semaAddressOf`)는 아무것도 세지 않는다.
- borrow 재대입(`ref = &b`)에는 lifetime 검사가 없다. `localDecl`의 검사는 `temp` lifetime만 본다. 블록 안의 `b`를 밖의
  `ref`에 넣으면 블록 뒤에 `ref`가 죽은 슬롯을 읽고, 그 슬롯을 재사용한 다음 지역 변수의 값이 나온다(b6: 777).

매뉴얼(`docs/docs.md` Borrows · Exclusive borrows)은 다음을 약속한다.

- "빌림은 값보다 오래 살 수 없다"
- "`&&`가 살아 있는 동안 다른 빌림은 없다"
- "`&`가 살아 있는 동안 `&&`는 없다"
- "컴파일러가 다른 빌림의 수명을 먼저 끝내려 시도한다(`elem := &a[2]; a << 4`는 OK)"

마지막 약속(비어휘적 lifetime, NLL)은 그때 구현이 없었다.

## 모델

지역 변수에 저장된 borrow는 같은 블록에서 그 변수의 이름이 나오는 마지막 문장이 끝날 때 끝난다. 소멸자가 있는 지역
변수는 블록 끝까지 산다(아래 "비어휘적 수명"). 저장되지 않은 borrow(호출 인자, 식 안의 `&x`, 수신자 borrow)는 그 문장이
끝나면 끝난다.

1. 지역 변수 `L`의 초기값이나 대입값이 borrow이고 부모 지역 변수 `P`를 알 수 있으면(`ExprResult.recParentLocal()`),
   `L.parent_local = P`로 묶고 `P`의 계수를 올린다. 여기서 borrow는 `&T` · `&&T`, 또는 그 둘을 품은 `borrow_only`
   값이다.
   - shared borrow는 `active_borrows`를, exclusive borrow는 `active_ex_borrows`를 올린다.
   - `L`의 borrow가 끝날 때(마지막 사용 문장 뒤, 또는 블록을 벗어나 `popLocals2`에서 빠질 때) 같은 계수를 내린다.
   - 숨은 지역 변수(`for` 루프의 `_iterable` 등)도 같다.
   - 대입으로 부모가 바뀌면 옛 부모의 계수를 내리고 새 부모의 계수를 올린다.
2. exclusive borrow를 만들 때(`&&x`, `&&self` 수신자) `P.active_borrows > 0`이거나 `P.active_ex_borrows > 0`이면 오류
   'This needs exclusive access to `a`, but another borrow of it is alive.'
3. shared borrow를 만들 때(`&x`, `&self` 수신자, `scope` 반환으로 파생된 borrow) `P.active_ex_borrows > 0`이면 오류
   'Cannot borrow `a` while an exclusive borrow of it is alive.'
4. 한 호출의 인자 안에서 exclusive borrow 인자의 부모 `P`가 다른 인자의 부모와 같으면 순서와 무관하게 오류 'Cannot pass
   an exclusive borrow of `a` together with another argument that borrows `a`.' 호출 안에서는 두 인자가 동시에 살아 있기
   때문이다. 여기서 다른 인자는 borrow이든 값이든 부모가 `P`인 식이다. 관리형도 borrow도 포인터도 아닌 값 인자는
   복사되어 빌리는 것이 없으므로 세지 않는다(아래 "R6 구현").
5. borrow를 담는 지역 변수 `L`에 부모가 `P`인 borrow를 대입할 때 `P`의 블록 깊이가 `L`의 블록 깊이보다 깊으면 오류
   '`ref` cannot outlive `b`.' 선언(`localDecl`)은 같은 블록이라 항상 통과한다. 기존 `temp` 검사('Cannot assign to local
   `ref` a value that has a shorter lifetime.')는 그대로 둔다.
6. `scope` 반환이 아닌 함수 결과는 borrow가 아니다. 구조체 필드나 컨테이너에 들어간 borrow(`Holder{p: &a}`,
   `o.v = View{a: &y}`)와 클로저가 잡은 borrow는, 그 값을 담은 지역 변수(borrow 컨테이너, pinned closure)가 주인을 빌린
   것으로 센다. 주인 하나는 `parent_local`에 적고 나머지는 대여로 적는다(`Chunk.borrow_loans`, 아래 "남은 구멍 조사"의
   R4).

매뉴얼의 "컴파일러가 다른 빌림의 수명을 먼저 끝낸다"는 아래 "비어휘적 수명"이 문장 단위로 한다.
`elem := &a[2]; a << 4`는 `elem`을 뒤에서 쓰지 않으면 되고, 쓰면 오류다.

## 기대 동작(scratchpad `f25/`)

| 스크립트 | 수정 전 | 수정 후 |
|---|---|---|
| bb1 `print(peek(&a)); a.append(4)` | 오류(과잉) | 통과 |
| bb3 `if: r := &a` 뒤 `a.append(4)` | 오류(과잉) | 통과 |
| ok1 블록 안 `ex := &&a` 뒤 밖에서 `r := &a` | 오류(과잉) | 통과(그 뒤 `r`이 살아 있는 동안 다시 `&&a`는 오류) |
| bb6 `r := &a; r.len(); a.append(4)` 같은 블록 | 오류 | 통과(`r`을 뒤에서 쓰지 않음, 비어휘적 lifetime) |
| b2 `elem := &a[2]; a.append(4)` 같은 블록 | 오류 | 통과(`elem`을 뒤에서 쓰지 않음). 뒤에서 `elem.*`를 쓰면 오류 |
| b7 `ex := &&a; r := &a[0]` | 통과 → 해제된 버퍼 읽기 | 오류(규칙 3) |
| exr `ex := &&a; r := &a` | 통과 | 오류(규칙 3) |
| ex2 `ex := &&a; ex2 := &&a` | 통과 | 오류(규칙 2) |
| b9 `grow(&&a, &a[0])` | 통과 → 해제된 버퍼 쓰기 | 오류(규칙 4) |
| b4 `append_to(&a[2], &&a)` | 오류 | 오류(규칙 4) |
| b6 블록 안 `ref = &b` | 통과 → 777 | 오류(규칙 5) |
| bb5 `a.append(4)` 뒤 `r := &a` | 통과 | 통과 |
| forloop `for a |x|: a.append(x)` | 오류 | 오류(`_iterable`이 `a`를 빌림) |

## 구현 메모

- `src/sema.zig`: `Local.active_ex_borrows` · `ex_borrow`를 더했다.
- `src/sema_borrow.zig`: `borrowOwner`(borrow 지역 변수를 따라 주인 지역 변수까지 간다) · `bindBorrowLocal` ·
  `unbindBorrowLocal` · `checkSharedBorrow` · `checkExclusiveBorrow` · `checkBorrowOutlives`. `sema_borrow.semaBorrow`는
  계수를 올리지 않고 exclusive borrow 검사만 하며, `sema_borrow.sema_ex_borrow2`는 두 계수를 본다.
- 묶는 곳은 셋이다.
  - `sema_local.localDecl`(지역 변수가 살아난 직후)
  - `sema_stmt`의 `for` 루프가 만드는 숨은 지역 변수 `_iterable`
  - 지역 변수 대입(옛 부모를 푼 뒤 새 부모를 묶는다)
- 푸는 곳도 셋이다.
  - `sema_local.popLocals2`
  - `sema_local.popBlock`. 안쪽 블록은 `popLocals2`를 거치지 않고 `varStack`을 자르므로 거기서도 푼다.
  - 비어휘적 lifetime의 `sema_stmt.endBorrowsAfter`
- `src/sema_func.zig`: 수신자 `T → &T` 변환에 exclusive borrow 검사를 넣었다. 같은 호출 안의 충돌은 `ArgBorrows`가
  인자마다 주인 지역 변수와 exclusive 여부를 모아 거부한다(인자는 최대 255개라 고정 배열). `matchFuncSig`와
  `matchGenericFuncRt`가 같이 쓴다.
- `src/builtins/core.cy` `Wyhash.final`: `scratch := [16]byte(0)`이 안쪽 `if` 블록에 있는데, 밖의 `input`이 그것을 빌려
  블록 뒤에 썼다. 규칙 5가 잡은 실제 use-after-scope이고, 슬롯이 재사용되지 않아 우연히 동작했다. 선언을 `input`과 같은
  깊이로 올렸다.
- `src/test/core/Array.cy`: `a2_view := a2[0..1]`이 최상위에 살아 있어 뒤의 `a2.remove(1)`이 규칙 2에 걸린다. 블록으로
  감쌌다.
- behavior 테스트 `memory/borrow_scope_release.cy`: 임시 borrow 뒤의 `append`, 블록 안의 `&` · `&a[0]` · `&&` 뒤에
  밖에서 다시 빌리기, borrow 복사, 루프 뒤의 `append`, 같은 깊이의 재대입.
- 오류 테스트: `memory/borrow_outlive_error.cy` · `borrow_while_exclusive_error.cy` · `exclusive_borrow_twice_error.cy`
  · `exclusive_borrow_arg_conflict_error.cy` · `receiver_borrow_while_exclusive_error.cy`.

## 남은 것

- 옛 06장 §7.1의 5번(`f(a, &a)`: 관리형 값과, 같은 지역 변수의 borrow)은 값 인자가 마지막 사용의 암시적 move가 되어 '`a`
  was moved at 4:3. Borrow it with `&a` or clone it to use it here.'로 막힌다(`project_last_use.md`).
- 2026-11-21(0.4.15..HEAD 리뷰): borrow 지역 변수를 거친 reborrow는 문장 동안만 허용하고, 지역 변수에 담을 때는 예외
  없이 검사한다(`checkBindBorrow`). 필드 · 원소 대입, option 감싸기, `if` 식의 결과에도 lifetime
  검사(`checkFieldBorrowOutlives`)가 붙었다. 그때 남긴 구멍 셋은 아래 "쓰는 자리 검사"에서 고쳤다.
- borrow 지역 변수를 거친 필드 대입(`r := &&o` 뒤 `r.v = ...`)의 lifetime 검사는 그 변수가 빌린 뿌리 주인의 깊이로 본다.
  그래서 `o`가 borrow 컨테이너면 `o`가 빌린 지역 변수의 이름이 문구에 나온다. 또 그 변수와 `o` 사이 깊이의 지역 변수를
  빌리는 대입도 거절한다(안전한 쪽).
- exclusive borrow의 복사가 살아 있는 동안 shared borrow를 지역 변수에 담는 것은 거절한다(`r2 := r` 뒤 `s := &r.xs[0]`).
  공유 검사가 복사를 가리지 않기 때문이다. 안전한 쪽이고 0.4.15와 같다.

## 쓰는 자리 검사 (2026-11-21)

상태: 구현됨. 사용자의 위임("결정을 위임합니다")을 받아 정했다.

### 배경

규칙 2 · 3은 borrow를 만드는 자리에서만 돈다. 이미 `&&T`인 값을 그대로 쓰는 자리에는 검사가 없어서 0.4.15부터 구멍 셋이
있었다.

- `fn foo(r &&Foo): s := &r.xs[0]; r.grow(); print(s.*)`, `for self.xs |x|: self.grow()`: `r` · `self`가 이미 `&&Foo`라
  수신자 변환이 없다.
- `h := Holder{r: &&f}` 뒤 `s := &h.r.xs[0]`, `h.r.grow()`: 필드에서 꺼낸 `&&Foo`도 그대로 넘어간다.
- `s := &g.xs[0]` 뒤 `g.xs = {7}`: 대입은 borrow를 만들지 않는다.

### 검토한 안

- A. borrow 컨테이너를 주인의 exclusive borrow로 센다. `h`가 사는 동안 `f`를 읽는 기존
  코드(`types/method_mut_self_array_field.cy`)가 깨지고, 둘째와 셋째 구멍은 그대로 남는다. 기각.
- B. 쓰는 자리 검사(채택). lifetime과 계수는 그대로 두고 검사 지점만 늘린다.
- C. 비어휘적 lifetime(마지막 사용 분석). 오류는 줄지만 선행 조사가 필요하다. B와 따로 얹을 수 있어 B를 먼저 넣었고, C는
  아래 "비어휘적 수명"으로 넣었다.
- D. 런타임 검사. 고성능 우선순위와 맞지 않아 기각.

### 규칙

7. `&&T` 매개변수(수신자 포함)에 넘기는 `&&T` 값이 지역 변수 `L`을 거쳐 읽은 것이면(`r`, `h.r`), 다른 지역 변수가 `L`의
   주인을 빌리고 있지 않아야 한다. 어기면 규칙 2와 같은 오류다. 다음은 다른 borrow로 세지 않는다.
   - `L` 자신의 기록.
   - `L`과 같은 borrow의 복사(`r2 := r`). 같은 값을 가리키므로 안쪽을 가리키는 포인터가 아니다.
   - `L`이 거쳐 온 borrow 컨테이너(`p := &&h`의 `h`).
   - 주인의 다른 필드 안을 가리키는 borrow(`for self.xs |x|:` 안의 `self.names.append(x)`). 필드는 주인에서 처음 읽는 것
     하나만 본다. 참조(`^T`)를 거치는 경로는 두 필드가 한 객체를 가리킬 수 있으므로 필드를 알 수 없는 것으로 둔다.
8. 옛 값을 해제하는 대입(지역 변수, 필드, 원소, `p.* = v`)은 대상 타입이 관리형일 때만 규칙 7과 같은 검사를 받는다.
   - 관리형이 아닌 값은 제자리에 쓰여 borrow가 가리키는 메모리가 그대로이므로 허용한다. 기존 테스트
     `functions/closure_borrow_stack_grow.cy`가 `c := &x`, `x = 7`, `c.*`를 쓰고, Zig · C의 포인터와 같은 동작이다.
     Rust는 이것도 거절한다.
   - 같은 까닭으로 자리 자체를 가리키는 borrow는 대입과 충돌하지 않는다. 주소, 필드, borrow의 역참조만으로 된 경로(`&x`,
     `&g.xs`, `&p.n`)가 그렇다.
   - 충돌하는 것은 호출(`@index_addr` 같은 `scope` 결과)을 거쳐 버퍼 안을 가리키는 borrow와 루프의 iterable이다.
     iterable은 자리 자체를 가리키는 borrow여도 충돌로 둔다. iterator가 버퍼 포인터를 쥘 수 있기 때문이다.
   - 규칙 7에는 이 예외가 없다. exclusive borrow는 메모리 안전만이 아니라 별칭이 없다는 약속이기 때문이다.
   - 빌려 둔 관리형 값의 `move`도 막는다. 새 주인이 버퍼를 해제하기 때문이다.
9. borrow 컨테이너를 거쳐 읽은 borrow(`&&h`, `&h.r.xs[0]`)는 그 컨테이너보다 오래 살 수 없다. 컨테이너 자신을 가리킬 수
   있기 때문이다. 컨테이너의 복사(`h2 = h`)는 해당하지 않는다.
10. `_`에 넣은 `&T` · `&&T`는 묶지 않는다. 다시 쓸 수 없으므로 문장과 함께 끝난다. 이 덕분에 빌더
    메서드(`_ = r.add(1)`)를 잇는 코드가 규칙 7에 걸리지 않는다. borrow 컨테이너는 소멸자가 블록 끝에 borrow를 읽을 수
    있어 그대로 묶는다.

### 깨지는 코드와 측정

- 순회 중에 `&&self` 메서드를 부르면(`for self.items |it|: self.log(it)`에서 `log`가 `&&self`) 오류가 된다. Rust의
  E0502와 같다.
- 저장소의 behavior 테스트, 표준 라이브러리, 예제에서 새 규칙에 걸린 것은 테스트
  둘뿐이었다(`functions/closure_borrow_stack_grow.cy`, `functions/packed_borrow_stack_grow.cy`, 둘 다 `int` 대입). 규칙
  8을 관리형으로 좁히기 전에 잰 것이고, 좁힌 뒤에는 없다. tars-agent에는 `.cy` 소스가 없어 생성 스크립트는 재지 못했다.
- 독립 탐침이 0.4.15 바이너리와 비교해 오탐 여섯을 찾았다. 그 가운데 넷(빌더 메서드의 `_ =`, 다른 필드, 다른 필드의
  원소, 자리 자체를 빌린 뒤의 재대입)은 필드 단위 구분, 자리 borrow 예외, 규칙 10으로 없앴다. 남긴 것은 아래 "남은 것"
  절의 '알고 둔 오탐'이다.

### 구현 메모

- `Local.borrow_via`: borrow를 읽어 온 borrow 컨테이너. borrow 지역 변수(`r := &&f`)를 거친 것은 그 변수의
  `borrow_via`를 물려받는다. 규칙 9 덕에 `borrow_via`가 가리키는 지역 변수는 항상 살아 있다.
- `Local.borrow_field` · `borrow_inline`: `borrowField2`가 borrow 식의 IR(`address_of` · `field` · `deref` · `scope`
  호출의 인자)을 지역 변수까지 따라가 구한다. 모르는 꼴은 "알 수 없음"이고 충돌로 본다.
- `Local.borrow_alias`: 복사 묶음의 첫 지역 변수. 묶음의 첫 변수가 먼저 사라지면 번호가 재사용될 수 있어, 복사로 보려면
  선언 타입도 같아야 한다.
- `checkExclusiveBorrowOf`는 계수가 남을 때만 `varStack`을 훑는다. 계수가 0인 경로는 전과 같다.
- `@set_index`(`&self`로 선언돼 있다)는 호출 뒤에, 고른 함수의 값 매개변수 타입이 관리형인지 보고 검사한다.

### 남은 것

독립 탐침(다른 에이전트, 스크립트 110여 개, 2026-11-21)에서 나온 구멍은 아래 "남은 구멍 조사"의 R1 · R3 · R4 · R5 ·
R6으로 닫았다.

알고 둔 오탐(안전하지만 거절):

- 같은 배열의 다른 원소: `e := &xs[0]` 뒤 `xs[1] = 'q'`(관리형 원소). Rust와 같다.
- 컨테이너에 복사해 둔 borrow: `h := Holder{r: r}` 뒤 `r.grow()`. 컨테이너가 안쪽을 가리키는 borrow를 담을 수도 있어
  구분하지 않는다.
- borrow 지역 변수를 거친 `scope` 결과를 지역 변수에 담는 것: `x := q.add(2)`(`checkBindBorrow`, 0.4.15에서는 됐다).
- 순회 중 `&&self` 메서드 호출: `for self.items |it|: self.note(it)`. 규칙 7 그대로다.

`Map`의 `m[k] = v`는 값이 관리형일 때만 검사한다. 재해시로 버킷이 옮겨 가는 경우는 따로 막지 않았다. 원소의 borrow를
지역 변수에 담을 수 없기 때문이다(`&m[k]`는 임시 값의 borrow라 거절된다).

## 남은 구멍 조사 (2026-11-21)

상태: 1 ~ 4안 구현됨(2026-11-21, 사용자 "continue"). 5안(R6)은 아래 "R6 구현"에서 안 A로 구현됨. 처음 요청은
조사였다("research to fix them"). 프로토타입 패치와 탐침 스크립트는 세션 scratchpad에 있었고 저장소에는 넣지 않았다.
아래 수치는 `5f5a130a` 위에 프로토타입을 얹어 탐침 132개와 behavior 테스트로 잰 것이다.

### 구멍과 뿌리

조사 중에 구멍 둘이 더 나왔다(E, F). 모두 0.4.15에도 있다.

| 구멍 | 예 | 뿌리 |
|---|---|---|
| A. 컨테이너를 `&&`가 아닌 꼴로 넘김 | `go(h)`, `go(&h)`, `go(Holder{r: r})` 안의 `h.r.grow()` | R1 |
| B2 · B3. option으로 감싼 배타 빌림 | `var o ?Holder`, `var o ?&&Foo` 뒤 `if o \|h\|: h.r.grow()` | R1 |
| C2. 컨테이너를 캡처한 클로저 | `b := &h`, `g := fn() => b.r.grow()` | R1 |
| B1. 배열 원소의 컨테이너 | `hs := []Holder{...}`, `hs[0].r.grow()` | R3 |
| E. 빌림을 담은 배열의 탈출 | `fn mk() -> []&int: x := 41; return {&x}` | R3 |
| B4. 필드만 바꾼 컨테이너 | `h.r = &&f` | R4 |
| F. 주인이 둘인 컨테이너 | `p := Pair{a: &&x, b: &&y}`는 `x`만 센다 | R4 |
| C1. 공유 빌림 뒤의 배타 빌림 | `b := &r`, `g := fn() => b.*.grow()` | R5 |
| D1. `&self`로 관리형 필드 대입 | `fn (&Foo) reset(): self.xs = {7}` | R6 |

- R1. exclusive borrow를 담은 컨테이너를 주인의 shared borrow로 센다.
- R3. 힙 버퍼에 든 borrow(`[]&int`, `[]Holder`)는 타입이 `borrow_only`가 아니어서 lifetime도 계수도 보지 않는다.
- R4. 지역 변수 하나가 주인 하나만 기록한다(`Local.parent_local`).
- R5. shared borrow를 거쳐 읽은 `&&T`를 exclusive하게 쓸 수 있다.
- R6. `&T`로 값을 바꿀 수 있다(매뉴얼의 `fn (&Foo) mutate()`).

### 안과 측정

1. R1: 타입 플래그 `TypeInfo.ex_borrow`를 두고, `bindBorrowLocal`이 그 타입의 지역 변수를 exclusive로 센다. 이 플래그는
   exclusive borrow이거나 그것을 담은 타입에 붙고 struct · option · result · vector · choice로 전파된다. 넘기는 자리의
   규칙 7도 이 플래그로 넓힌다(`go(Holder{r: r})`). 약 25줄. 추천.
   - 닫히는 탐침: A 전부, B2, B3, C2(12개 중 8개).
   - 깨지는 것: 컨테이너가 사는 동안 주인을 읽는 코드. `h := Holder{r: &&f}` 뒤 `f.items.len()`이 그렇다. `r := &&f` 뒤
     `f.xs.len()`이 이미 오류인 것과 같은 규칙이 된다. 저장소에서는 `types/method_mut_self_array_field.cy` 118행
     하나다(블록으로 감싸면 된다).
   - 앞의 "검토한 안 A"와 같은 방향이다. 그때는 둘째와 셋째 구멍을 못 닫아 기각했다. 쓰는 자리 검사가 들어간 지금은 남은
     구멍의 대부분을 닫는다.
2. R3: 버퍼 타입에 `borrow_only`를 전파하거나, 힙 컨테이너의 타입 인자로 borrow 타입을 쓰는 것을 거절한다. 추천은 거절
   쪽.
   - 포인터 타입에 전파하는 프로토타입은 B1 · E를 닫지만, 기존 기능인 `[3]&int`(inline vector)가 core의 `Ptr[T]`
     변환에서 깨졌다(`functions/payload_borrow_stack_grow.cy`, `packed_borrow_stack_grow.cy`). 그래서 전파하려면
     포인터가 아니라 템플릿 인스턴스에 해야 한다(타입 인자가 `borrow_only`면 인스턴스도).
   - 그렇게 전파하면 `[]&int`를 만드는 core 함수가 'Returning a borrow container requires a `scope` modifier.'에 걸려
     `[]&int`를 사실상 쓸 수 없게 된다.
   - 저장소(테스트 · std · 예제 · 매뉴얼)에는 `[]&T` · `Array[&T]`를 쓰거나 borrow를 `Map`의 값으로 쓰는 곳이 없다.
     그래서 거절하는 것이 더 단순한 안이다.
3. R4: 추가 대여 목록을 둔다. B4 · F를 닫는다. 약 120줄.
   - 주인을 하나로 합치는 곳은 넷이다(struct 리터럴 둘, `if` 식, 클로저 캡처의 `shorterOwner`). 여기서 버려지는 주인을
     문장 단위 대기 목록에 넣고, `bindBorrowLocal`이 그 지역 변수의 대여로 옮겨 주인 계수를 올린다.
   - 필드 대입(`h.r = &&f`)은 왼쪽 뿌리 지역 변수에 대여를 더한다.
   - 지역 변수가 사라질 때 계수를 내린다.
   - `checkExclusiveBorrowOfField`의 느린 경로가 대여도 훑는다. 대여가 없으면 비용도 없다.
4. R5: `&&T` 매개변수에 넘기는 값의 경로가 shared borrow를 지나면 거절한다. Rust에서 `&&mut T`가 공유 접근만 주는 것과
   같다. behavior 테스트(실행된 범위)에서 재니 걸리는 곳이 0건이었다. C1을 닫는다. 약 30줄.
5. R6: 관리형 필드 대입에 `&&self`를 요구한다. 같은 실행에서 재니 59건 이상이 걸렸다(std의 `json` · `peg` · `time` ·
   `cy` · `core`, `docs/gen-docs.cy`, `src/tools/cbindgen.cy`). shard가 첫 실패에서 멈추므로 이 수는 하한이다. 패치로는
   할 수 없다. `&T`의 뜻을 바꾸는 언어 결정이다.

### 권고 순서

- 1(R1)과 4(R5)는 작고 저장소 코드가 거의 깨지지 않는다. 같이 넣는다.
- 2(R3)는 거절하는 오류로 넣는다. 저장소에 쓰는 곳이 없다.
- 3(R4)은 그다음에 넣는다. 다른 안과 독립적이다.
- 5(R6)는 `&T`를 거친 쓰기를 관리형이 아닌 값으로 좁히는 언어 결정이라 std를 함께 고쳐야 한다. 아래 "R6 다시 재기"에서
  정했다.

### 구현 결과 (2026-11-21)

- 1안(R1)과 4안(R5)은 조사한 대로 넣었다(`TypeInfo.ex_borrow`, `readThroughShared`). 저장소에서 고친 것은
  `types/method_mut_self_array_field.cy` 하나다.
- 2안(R3)은 거절로 넣었다. 문구는 '`[]&int` keeps values of the borrow type `&int` in a buffer, where a borrow is not
  checked. Use an owned type, `^T` or a vector `[N]T`.'다(`sema_type.reportBorrowInBuffer`).
  - 판정은 "템플릿 인스턴스에 borrow 필드가 없는데 타입 인자가 `borrow_only`"다. borrow를 필드로 직접 가진
    인스턴스(`[3]&int`, option, 사용자 템플릿 struct)는 스스로 `borrow_only`가 되어 걸리지 않는다.
  - 타입 인자가 아직 해석되지 않은 struct일 수 있다(`type Tree: kids []Tree`, borrow 필드는 뒤에). 이때는
    `Compiler.pending_buffer_args`에 두었다가 그 struct가 borrow를 담은 것으로 해석될 때 거절한다. 전에는 이 꼴이 core의
    `PtrSpan[Tree]`에서 우연히 걸려 오류가 core 안을 가리켰다.
- 3안(R4)은 `Chunk.borrow_loans`로 넣었다.
  - 대기 목록은 문장 단위다. 그래서 한 문장 안에서 값에 들어가지 않고 버려진 borrow 리터럴의 주인도 그 문장이 묶는 지역
    변수의 대여가 된다. 안전한 쪽으로 넘치게 잡는 것이다.
  - 대여가 있는 지역 변수를 exclusive하게 쓰려면 대여한 주인마다 다른 borrow가 없어야 한다. 복사와 필드 구분의 예외는
    주지 않는다.
- 탐침 132개 가운데 쓰레기 값을 내는 것은 R6의 둘(`&self` 메서드의 관리형 필드 대입, 인자만으로 재현되는 꼴)만 남았다.

### R6 다시 재기 (2026-11-21)

상태: 안 A로 구현됨(아래 "R6 구현"). 조사 때는 결정을 사용자에게 남겼다. 위 5안의 "59건 이상"은 첫 실패에서 멈춘
하한이었고, 꼴도 하나만 셌다.

- 구멍은 관리형 필드 대입보다 넓다. `&T`를 거친 자리에서 `&&`를 만드는 것도 같은 구멍이다. 4안(R5)은 이미 있는 `&&T`
  값을 shared borrow를 거쳐 쓰는 것만 막았다.
  - `fn (&Foo) grow(): for 0..100 |i|: self.xs.append(i)`가 있을 때 `s := &f.xs[0]`을 둔 채 `f.grow()`를 부르면
    `print(s.*)`는 해제된 버퍼를 읽는다(Debug에서 `6148914691236517205`).
  - `fn set(f &[]int): f.* = {9}`도 같다.
- 뿌리는 그대로 R6이다. `&T`로 값을 바꿀 수 있어서, 부르는 쪽이 같은 주인의 다른 shared borrow를 든 채 넘길 수 있다.
- 두 자리(`checkFieldWriteAccess`의 관리형 대입, `sema_ex_borrow2`의 `&&` 생성)에서 경로가 `&T`를 지나면 기록하는 Debug
  CLI를 만들었다. 이것으로 `src/test` · `src/std` · `src/tools` · `docs` · `examples`의 `.cy` 655개를
  `cyber compile`했다. 고유한 자리는 179곳이다(대입 100, `&&` 생성 79). 인스턴스화되지 않은 템플릿 본문은 빠지므로
  여전히 하한이다.

| 곳 | 자리 |
|---|---|
| `peg` | 41 |
| `src/test`(그중 `modules/json.cy` 15) | 37 |
| `regex` | 29 |
| `json` | 25 |
| `src/tools` | 12 |
| `toon` | 10 |
| `time` | 9 |
| `docs`(`gen-docs.cy` · `gen-api-json.cy`) | 8 |
| `cy` | 4 |
| `examples` | 3 |
| `core` | 1(`Scope.run`의 `self.fibers[kept] = child`) |

- core는 이미 `&&` 규율로 쓰여 있다. 걸리는 것은 `&self`로 상태를 바꾸는 std 모듈(파서 · 매처)과 그 꼴을 따라 쓴
  스크립트다.
- 안:
  - A. Rust식 규칙: `&T`를 거친 관리형 값의 대입과 `&&` 생성을 거절한다. 관리형이 아닌 값의 대입은 제자리 쓰기라 그대로
    둔다. 구멍이 닫힌다. 다만 179곳보다 넓게 고쳐야 한다. 수신자를 `&&Foo`로 바꾸면 그 메서드를 `&Foo`로 부르던 곳과
    규칙 7(다른 borrow를 든 채 exclusive하게 쓰는 것)에 걸리는 곳이 따라 깨지기 때문이다. tars-agent의 스크립트 ·
    프롬프트 문서도 대상이다.
  - B. 효과 추론: 본문이 `&T` 매개변수를 거쳐 쓰는 함수를 표시하고, 부르는 자리에서 그 인자를 exclusive하게 쓰는 것으로
    검사한다. 소스는 충돌하는 호출만 깨진다. 본문 검사 순서(뒤에 오는 함수 · 재귀)와 함수 값 · trait · host 함수에서는
    알 수 없어 구멍이 남는다.
  - C. 그대로 두고 한계로 적는다.
- 추천: A. B는 닫지 못하는 길이 남아, 들인 복잡도만큼의 보장이 없다.

### R6 구현 (2026-11-21)

결정(2026-11-21, 사용자): "다음 판에서 오류로 할 필요 없음. 이 버전에서 잡고 넘어간다. 1.0 전까지 깨지는 것을 허용한다."
이에 따라 경고 단계 없이 안 A를 오류로 넣었다.

- 규칙: shared borrow `&T`를 거쳐 닿는 자리에서는 두 가지를 할 수 없다.
  - 관리형 값을 바꾸는 것(대입 · 원소 대입 · `p.* = v`). 'Cannot replace a managed value through a shared borrow.
    Declare the borrow as `&&T`.'
  - `&&`를 만드는 것(제자리 메서드 `self.xs.append(v)`, `&&self.xs`). 'Cannot borrow exclusively through a shared
    borrow. Declare the borrow as `&&T`.'
- 그대로 되는 것:
  - 관리형이 아닌 값의 대입(`self.n += 1`, `n.* += 1`)
  - 참조 · 포인터 뒤(`self.node.xs.append(1)`의 `node ^Node`)
  - `@deinit` 본문. 끝나는 값에 닿는 것은 소멸자뿐이다.
- 판정은 `sema_borrow.placeThroughShared`가 한다. IR 경로(`deref` · `field` · `address_of`)를 뿌리 쪽으로 따라가며
  타입이 `&T`인 식을 만나면 참, 포인터를 만나면 거짓이다. borrow를 돌려주는 호출(`@index_addr`)은 첫 인자(수신자)를
  따라간다. 검사 자리는 `checkFieldWriteAccess`(관리형 대입 넷)와 `sema_ex_borrow2`(`&&` 생성)다.
- 같이 푼 것: `&&` 인자와 주인이 같은 다른 인자의 충돌 검사(`matchFuncSig`)에서, 관리형도 borrow도 포인터도 아닌 값은
  뺀다(`self.fail(self.pos, msg)`). 복사되는 값이라 빌리는 것이 없다. 이것을 풀지 않으면 `&&self` 메서드를 거의 쓸 수
  없다.
- 옮긴 것:
  - core `Scope`의 `start` · `join` · `abort` · `@deinit`과 `@scope_join` · `@scope_abort`(`scope` 블록은 exclusive
    borrow를 넘긴다)
  - `PtrSpan.set_backwards`(포인터 색인으로)
  - std `json` · `toon` · `regex` · `peg` · `time`의 `diag &Diag` → `&&Diag`와 내부 `Parser` · `Writer` · `Builder` ·
    `Scan` · `Decoder` · `Encoder`의 수신자
  - `json.Object.set` · `remove`, `cy`의 `REPL`, `src/tokenizer.cy`, 도구 · 예제
  - `Peg` · `Regex` · `Date` 같은 값의 메서드는 `&` 그대로다.
- 따라 깨지는 것:
  - `^T`로 `&&` 메서드를 부르면 'write `s.*.start(...)`'에 걸린다(이미 있던 규칙). `^Scope`에 `start` · `join`을 부르던
    코드가 그렇다.
  - 순회 중 `&&self` 메서드 호출(규칙 7)은 인덱스 순회로 바꾼다(`peg` · `regex`에서 한 곳씩).
- 방법: 검사를 기록 모드로 두고 저장소의 `.cy`를 모두 컴파일해 자리를 모았다. 그다음 수신자를 바꾸고, 오류 모드에서 따라
  깨지는 곳을 차례로 고쳤다. 끝에 변경 전 CLI와 새 CLI로 `.cy` 전부를 돌려, 첫 오류나 종료 코드가 달라진 파일이 의도한
  것뿐인지 봤다.
- 남은 것: 인스턴스화되지 않은 템플릿 본문은 쓰일 때 걸린다. `^T` 참조 뒤의 값은 여전히 세지 않는다(참조는 공유 소유).


### 비어휘적 수명 (2026-11-21)

결정: `docs/study/11-design-principles-review.md` 2.7의 "마지막 사용 분석은 0.5 뒤 첫 과제, 첫 소비자 C"(사용자,
2026-11-20). 0.5 범위가 0.4.16으로 나가서 이어 했다.

- 규칙: 블록의 문장이 선언한 지역 변수가 borrow를 담을 수 있는 타입(`borrow_only`)이고 소멸자가 없으면(`isManaged()`가
  거짓), 그 borrow는 블록 끝까지 가지 않는다. 같은 블록에서 그 변수의 이름이 나오는 마지막 문장이 끝날 때 끝난다.
  - Rust 2018 NLL과 같은 쪽이지만 단위가 문장이다. `elem := &a[2]; print(elem.*); a << 4`가 된다.
  - 마지막으로 이름이 나오는 문장이 반복문이면 그 반복문이 끝날 때 끝난다.
- 소멸자가 있는 지역 변수(관리형 필드를 함께 품은 borrow 컨테이너, borrow를 잡은 클로저)는 그대로 블록 끝까지다.
  소멸자는 블록 끝에서 돌고 borrow를 읽을 수 있다(Rust의 drop check). 클로저의 해제는 borrow를 읽지 않지만 처음 판은
  좁게 잡았다.
- 판정은 sema 안의 선행 조사다(`sema_stmt.endBorrowsAfter` · `lastNamingStmt`). 지역 변수를 선언한 문장 뒤에 오는 같은
  블록의 문장마다, 소스 텍스트에 이름이 단어로 나오는지 본다.
  - 문장 `k`의 범위는 `pos(k)`부터 다음 문장의 `pos`까지다. 마지막 문장은 `end()`의 줄 끝까지다.
  - 안쪽 블록 · 람다 · 보간 안의 언급도 잡힌다.
  - 주석 · 문자열 · 구조체 리터럴의 필드 이름(`Holder{r: ...}`)도 언급으로 센다. borrow가 길어지는 쪽이라 안전하다.
  - `.` 하나 뒤의 이름(`h.r`, `a.len()`)은 멤버라 세지 않는다. `..` 뒤(`0..n`)는 센다.
  - 문장의 소스가 다르면(템플릿 노드) 끝내지 않는다.
- 안전망: borrow를 끝낸 지역 변수에는 `Local.borrow_ended`를 단다. 그 뒤 이름 조회(`lookupIdent2` ·
  `lookupParentLocal`)가 그 변수에 닿으면 'Internal error: the borrow of `x` was ended before this use.'로 컴파일을
  멈춘다. 그래서 판정이 언급을 놓치면 받아들이지 않고 멈춘다.
- 계수는 `unbindBorrowLocal`로 내린다. 블록 끝에서 하던 것을 앞당긴 것이다. 복사본(`r2 := r`)과 필드 · 컨테이너에 넣은
  borrow는 자기 계수나 `BorrowLoan`을 따로 두므로 원래 지역 변수가 끝나도 남는다.
- 다음은 그대로 어휘적이다.
  - REPL의 최상위(`persist_main`). 뒤 입력이 지역 변수를 읽는다.
  - `for` 캡처 · `if` 언랩처럼 블록 문장이 선언하지 않은 지역 변수.
  - `s.start`의 인자 borrow(`scope_borrows`).
- IR 위의 역방향 활성 분석(2.4의 A)과는 다르다. borrow 검사는 IR을 만들며 함께 돌아 IR 분석의 결과를 쓸 수 없다. B · D ·
  E(버퍼 재사용 · 암시적 move · 분기 안 move)도 A 없이, sema가 move 상태를 앞에서부터 따라가는 것으로
  넣었다(`project_last_use.md`).
- 깨지는 것은 없다. 거절하던 코드를 받아들이는 쪽이다. 오류 예제와 테스트 가운데 borrow를 뒤에서 쓰지 않던 것은 뒤에서
  쓰게 고쳤다.

### 갈래가 주는 빌림 (2026-11-22)

0.4.17 뒤의 탐침이다(사용자: "빌림 검사의 남은 구멍"). 비어휘적 lifetime, 암시적 move, 버퍼 재사용이 borrow 검사와
만나는 자리를 30여 개 스크립트로 봤다. 그쪽은 모두 막혀 있었다.

- borrow가 있으면 move는 'Cannot move'로 거절한다.
- `active_borrows`가 있으면 버퍼를 재사용하지 않는다.
- `&&` 캡처는 거절한다.
- 스레드와 generator의 borrow 인자는 거절한다.

대신 여러 분기 중 하나가 borrow를 주는 식에서 주인을 잃는 구멍이 나왔다. 모두 0.4.17에도 있다.

| 꼴 | 증상 | 원인 |
|---|---|---|
| `e := switch x: case 1 => &a[0] ...` 뒤 `a << i` | 해제된 메모리를 읽음 | `semaSwitchExpr`의 결과에 주인이 없었다 |
| 같은 꼴의 `&&a` 두 갈래 | exclusive borrow 둘 | 같음 |
| 안쪽 블록의 `r = switch x: case 1 => &z` | borrow가 `z`보다 오래 삶 | 같음(lifetime 검사가 주인을 못 찾음) |
| `o ?else &a[0]`, `o ?else &y`(`o`가 `&a[0]`을 담음) | 해제된 메모리를 읽음 | `?else` · `!else`의 결과에 주인이 없었다 |
| `if (c) &y else &a[0]` | 해제된 메모리를 읽음 | borrow 지역 변수(`&T`)에는 대여를 기록하지 않아 두 주인 중 하나만 셌다 |
| `r := f(&a)`(`-> scope !&int`) 뒤 `a << i`, `r !else ...` | 해제된 메모리를 읽음 | `!T`가 `borrow_only`를 전파하지 않았다 |
| `e := f(&a)!` 뒤 블록 끝 | 컴파일러 panic(index out of bounds) | `!`의 결과가 문장의 임시 지역 변수를 주인으로 기록했고, 그 변수가 사라진 뒤 비어휘적 lifetime이 그 번호를 읽었다 |

- 고친 것: 분기마다 주인을 모으는 `sema_borrow.joinBranchOwner`를 만들었다. `if` 식이 하던 `noteBorrowOwner` ·
  `shorterOwner`를 묶은 것이다. 이것을 `switch` 식(`SwitchInfo.borrow_owner`), `?else` · `!else`(옵션 · 결과 쪽과 기본값
  쪽), 블록 꼴(옵션 · 결과 쪽)에 쓴다. 식의 결과는 `parent_local`에 가장 먼저 사라지는 주인을 달고, 나머지는 묶는 지역
  변수의 대여(`Chunk.borrow_loans`)가 된다.
- `bindBorrowLocal`이 borrow 지역 변수에도 대여를 기록한다. 전에는 borrow 컨테이너에만 기록했다(이유는 남아 있지 않다).
  대기 목록은 문장 단위라 넘치게 잡힐 수 있지만 안전한 쪽이고, 저장소의 `.cy`에서 결과가 달라진 파일은 없었다.
- `resolveResultType`이 `?T`처럼 `borrow_only` · `ex_borrow`를 전파한다. 그래서 `!&T`를 돌려주는 함수는 `scope`가
  필요하다. 깨지는 변경이고, 저장소에서 걸리는 것은 테스트 하나뿐이다. `!`는 새 결과(`f(&a)!`)의 borrow payload에 결과의
  주인을 넘긴다.
- 확인한 것 중 막혀 있던 것: `.?`(임시의 borrow라 거절), `if` 식의 `&&` 두 분기, 구조체에 복사한 borrow, `scope` 함수
  결과, 같은 이름의 안쪽 블록 지역 변수.
- 남은 것: 앞 절들의 남은 것과 같다(`^T` 참조 뒤의 값, 인스턴스화되지 않은 템플릿 본문).


### 다른 컨테이너의 자리를 가리키는 컨테이너 · 매개변수 저장 (2026-11-22)

`26f2c7d8`(컨테이너에서 꺼낸 borrow의 복사를 주인에 묶음) 뒤에 구멍 일곱이 남아 있었다. 모두 실행하면 쓰레기 값이나
해제된 메모리를 읽었다. 1.0 전이라 경고 없이 오류로 넣었다.

| 꼴 | 원인 | 고친 것 |
|---|---|---|
| `h := H{b: &w.x}` · `h.b = &w.x` 뒤 바깥 `r = h`, 바깥 `h = H{b: &w.x}` | 복사(`value_local`)와 대기 목록의 자리 항목(`BorrowOwner.place`)에는 `w`를 보는 검사가 없었다 | 자리를 가리킬 수 있는 지역 변수의 복사는 그 변수보다 오래 살 수 없다(`placeStart` · `checkPlaces`). 자리 항목도 검사한다 |
| `hr := &h` 뒤 바깥 `pp = &hr.b`, `r = hr` | borrow 지역 변수를 거친 자리는 `checkViaOutlives`가 건너뛰었다 | borrow 지역 변수는 `borrow_via`를 따라 컨테이너까지 간다 |
| `hr := &h`, `h.b = &z`, `r = hr.b`, 또는 `a << 4` 뒤 `hr.b.*` | 비어휘적 lifetime이 `h`를 이름이 마지막으로 나온 문장 뒤에 끝내서 `h`의 대여가 사라졌다 | 다른 살아 있는 지역 변수가 `h`를 가리키면(`borrow_via` 사슬, 또는 어딘가의 자리를 담음 `borrow_places`) 끝내지 않고 다음 문장에서 다시 본다(`isPointedInto`) |
| `h.o = &w.x` 뒤 `if h.o \|q\|: r = q` | `semaWrapSome`이 결과의 주인을 뿌리 주인으로 바꾸며 자리 정보를 잃었다 | 감쌀 때 `noteBorrowValue`로 자리와 복사 대여를 적는다(`semaInitCunionCase`도) |
| `pp.* = &z` | 역참조 대입에 lifetime 검사도 대여도 없었다 | 필드 대입과 같은 `checkFieldBorrowOutlives` · `addFieldBorrowLoan` |
| `return &w.x`, `return h`(`h`가 `&w.x`를 담음), `scope h H`의 `return &h.x` | 반환 검사가 뿌리 주인만 봤다 | 함수의 지역 메모리를 가리키거나(`pointsIntoFrame`) 자리를 가리킬 수 있으면 오류. 꺼낸 복사(`return h.b`)의 대여도 본다 |
| `fn f(h &&H, p &int): h.b = p` | 주인이 매개변수면 "뒤의 값" 검사를 건너뛰었다 | 아래 규칙 |

- 언랩 캡처(`|q|`)는 payload의 복사다. 옵션이 지역 변수의 복사이거나 컨테이너에서 꺼낸 것이면(`if o |q|`, `if h.o |q|`)
  캡처는 그 지역 변수를 가리키지 않는다(`bindCaptureCopy`). `for xs |p|`의 `Vector` · `Span`의 `next`도 원소의 복사로
  본다. 사용자 정의 `scope` `next`는 원소 안을 가리킬 수 있어 그대로 지역 변수에 묶는다.
- 매개변수 저장 규칙: 매개변수 뒤의 값(`&T` · `&&T` · `^T` 매개변수)에는 그 함수의 `scope` borrow 매개변수가 빌린 것만
  넣을 수 있다. 다른 매개변수(값 매개변수 포함)의 borrow를 넣으면 'The value behind `h` cannot outlive `p`.'
  - 부르는 쪽은 `scope` 인자가 있으면 다른 borrow 인자 가운데 borrow 컨테이너 타입을 가리키는 것을 모두 본다. 그
    하나하나에 `scope` 인자를 필드에 넣은 것처럼 검사하고 대여를 더한다(`ArgBorrows.lendScopeArg`, 제너릭 인스턴스도).
    함수가 실제로 넣지 않아도 넣은 것으로 본다(안전한 쪽).
  - 고른 까닭: Rust의 lifetime 매개변수(`fn set<'a>(&mut self: Outer<'a>, p: &'a i32)`)를 새 문법 없이 `scope` 하나로
    나타낸다.
  - 버린 안은 본문 요약(어느 매개변수를 어디에 넣는지)을 부르는 자리에 넘기는 것이다. 검사 순서(뒤에 오는 함수, 재귀)와
    함수 값에서 알 수 없어 버렸다.
  - 저장소에서 깨진 것은 테스트 하나뿐이다(`borrow_copy_out_place_ex_error.cy`의 `put`에 `scope`를 붙임).
  - `scope`가 값 매개변수(`scope h H`)면 받지 않는다. 복사가 호출과 함께 끝나기 때문이다.
- 역참조 대입의 오류 문구는 borrow의 뿌리 주인 이름을 쓴다. `pp := &r`, `r := &y` 뒤 `pp.* = &z`는 '`y` cannot outlive
  `z`.'다. `r := &&o; r.v = ...`와 같은 식이다. 판정은 안전한 쪽이다(뿌리 주인은 `r`보다 오래 산다).
- 알고 둔 오탐은 둘이다.
  - 자리를 담은 지역 변수(`borrow_places`)가 살아 있는 동안은 같은 블록의 다른 컨테이너도 비어휘적으로 끝나지 않는다.
    어느 지역 변수를 가리키는지 기록하지 않기 때문이다.
  - `hr := &h`로 읽은 `return hr.b`는 `h`가 자리를 담지 않아도 거절한다.
- 되는 것을 보는 테스트: `memory/borrow_place_valid.cy`.
- 오류 테스트: `borrow_place_copy_error` · `borrow_place_field_copy_error` · `borrow_place_assign_error` ·
  `borrow_via_place_error` · `borrow_via_copy_error` · `borrow_unwrap_place_error` · `borrow_last_use_via_error` ·
  `borrow_last_use_via_lend_error` · `borrow_deref_store_outlive_error` · `borrow_deref_store_lend_error` ·
  `borrow_return_place_error` · `borrow_return_place_field_error` · `borrow_return_param_place_error` ·
  `borrow_param_store_error` · `borrow_scope_param_store_error`.
- 남은 것: 자리 대상 지역 변수를 변수마다 목록으로 적으면(`borrow_places`를 지역 변수 id 목록으로) 위 오탐이 줄고,
  역참조 대입 문구가 borrow 지역 변수(`r`)를 짚을 수 있다.

### 자리 대상 지역 목록 (2026-11-26)

위 절의 알고 둔 오탐 둘을 없앴다(사용자: 남은 것의 정리, 결정 위임). 둘 다 거절하던 코드를 받아들이는 쪽이다.

| 꼴 | 전 | 원인 | 고친 것 |
|---|---|---|---|
| `g := H{b: &w.x}`가 사는 동안 같은 블록의 `h := H{b: &a[0]}` 마지막 사용 뒤 `a << 3` | 'Expected exclusive access. There is another active borrow to `a`.' | `isPointedInto`가 자리를 담은 지역 변수가 하나라도 살아 있으면 모든 지역 변수를 끝내지 않았다 | 자리를 담은 지역 변수마다 가리킬 수 있는 지역 변수를 적는다(`Chunk.borrow_place_targets`). 그 변수(와 그 변수가 `borrow_via`로 가리키는 지역 변수)만 끝내지 않는다 |
| `hr := &h`, `r := hr.b`(또는 `r = hr.b`) 뒤 `return r`(`h`는 자리를 담지 않음) | 'Expected to return a borrow from the same scope as `p`.' | borrow 지역 변수를 거쳐 꺼낸 복사를 자리를 담은 값으로 보고(`localPlaceFree(hr)`가 `borrow_via`만 보고 거짓), `r.borrow_via`를 `h`로 적었다 | borrow 지역 변수를 거친 복사는 `copyOutStart`가 닿는 컨테이너를 본다. 그 컨테이너가 자리를 담지 않으면 복사도 자리가 없고 `borrow_via`가 없다 |

- 목록 항목은 `{local, target}`이다. `target`이 `cy.NullId`면 아무 지역 변수나 가리킬 수 있다는 뜻이다. `&&h`를 넘긴
  뒤에는 함수가 무엇을 넣었는지 모르므로 그렇게 적는다. `borrow_places`가 참인데 항목이 없을 때도 아무 지역 변수로 본다.
  놓친 경로가 있어도 전처럼 보수적으로 남게 하려는 것이다.
- 적는 대상은 꼴에 따라 다르다.
  - 자리의 borrow(`&w.x`, `&hr.b`)는 그 지역 변수 자신과 그 변수의 `borrow_via` 사슬, 그리고 사슬의 각 지역 변수가 담은
    자리의 대상을 적는다.
  - 복사(`g2 := g`, `h.b`, `gr.p`)는 원본 자신을 빼고 같은 것을 적는다. 복사는 원본이 가리키는 곳을 가리키지, 원본 안을
    가리키지 않는다.
  - 대기 목록의 자리 항목에는 복사인지(`BorrowOwner.place_copy`)를 같이 적는다.
- 적는 곳: `bindBorrowLocal`, `addFieldBorrowLoan`, `bindCaptureCopy`, `sema_ex_borrow2`(아무 지역 변수).
- 지우는 곳: `unbindBorrowLocal`(그 지역 변수의 항목), `truncateBorrowLoans`(사라지는 지역 변수의 항목). 항목의 대상이
  사라진 뒤 같은 번호를 받은 지역 변수는 오탐만 낳는다(안전한 쪽).
- 판정: 살아 있는 다른 지역 변수가 `local`을 가리키려면, 그 변수의 `borrow_via` 사슬이나 자리 항목 대상의 `borrow_via`
  사슬에 `local`이 있어야 한다. 대상이 자리를 담은 다른 지역 변수면 그 변수가 살아 있는 동안 자기 대상을 붙잡는다.
  그래서 대상의 대상까지 따라가지 않는다.
- borrow 지역 변수를 거친 복사(`hr.b`)가 컨테이너보다 오래 살 수 있는 것은 전부터 같다(`borrow_place_valid.cy`).
  컨테이너가 자리를 담았으면 복사의 `borrow_via`는 그 컨테이너다(`copyOutStart`). 이때는 lifetime 검사 · 반환 검사 ·
  비어휘적 lifetime이 전처럼 복사를 컨테이너에 묶는다.
- HANDOFF에는 `r = xs[0]` · `r = h.b`가 컨테이너를 주인으로 본다는 것이 남은 일로 적혀 있었다. 이것은 0.4.18의
  `copyOutOf`(컨테이너 안 borrow의 복사)로 이미 풀려 있었다. 블록 안의 `xs`, `h`, `h.inner.b`, `h.o`에서 바깥 `r`로
  복사가 된다.
- 남은 보수성은 자리를 담은 컨테이너에서 꺼낸 복사가 자리 대상(`w`)이 아니라 컨테이너(`h`)에 묶이는 것이다. lifetime
  검사(`checkPlaces`)는 시작 지역 변수 하나와 그 `borrow_via` 사슬을 따라가는 구조다. 대상이 여럿이거나 아무 지역
  변수(`&&h`)면 시작 지역 변수를 정할 수 없어 바꾸지 않았다. 컨테이너는 대상보다 오래 살 수 없으므로 안전한 쪽이다.
- 테스트: `memory/borrow_last_use_place.cy`(되는 것), `borrow_last_use_place_error` · `borrow_last_use_place_copy_error`
  · `borrow_last_use_place_through_error` · `borrow_return_via_place_error` · `borrow_via_place_bind_error`.
- 남은 것: `&&h`를 넘긴 컨테이너는 아무 지역 변수를 가리킨다고 봤다(2026-11-26 아래 절에서 해결). 역참조 대입 문구가
  borrow 지역 변수(`r`)를 짚게 하는 것, `&self` 메서드의 관리형 필드 대입(언어 결정)은 그대로다.

### `&&h` 인자의 자리 대상과 늦게 받은 자리 (2026-11-26)

위 절의 남은 것을 고쳤다. 고치며 탐침하다 구멍(F-216)을 찾아 함께 고쳤다.

- `sema_ex_borrow2`는 `&&h`를 만들 때마다 `h`에 "아무 지역 변수" 자리 항목을 적었다. 이제 두 경우는 적지 않는다.
  - borrow를 담을 수 없는 값(`type.info.borrow_only`가 거짓). `&&xs`의 `Array[int]` 등이다. 함수가 거기 borrow를 넣을 수
    없다.
  - `matchFuncSig`가 `&&T` 매개변수에 맞추는 인자 노드가 바로 그 `&&h`인 경우(`Chunk.ex_borrow_arg`, 수신자 `g.set(..)`
    포함). 함수가 `h`에 넣을 수 있는 것은 `scope` 인자뿐이다(`checkFieldOwner`). 그 인자가 가리키는 곳은 그 호출의
    `ArgBorrows.lendScopeArg` → `addFieldBorrowLoan`이 적는다. 함수 값 호출도 `matchFuncSig`를 지나고, `scope`는
    `FuncSig`의 키라 함수 타입이 그것을 잃지 않는다.
- 다음은 전처럼 보수적이다.
  - `matchGenericFuncRt`: 매개변수 타입이 인스턴스 전에는 정해지지 않는다.
  - `p := &&h`처럼 지역 변수에 담거나 `Holder{r: &&h}`에 담은 것: 뒤에 무엇을 거쳐 넣을지 모르므로 아무 지역 변수로 본다.
- 탐침에서 찾은 구멍 F-216: 처음에 borrow가 없는 컨테이너가 나중에 `w`를 가리키는 경우다. `g := G{p: none}`(`p ?&W`) 뒤
  `g.p = &w`나 `g.set(&w)`가 그렇다. 이때 `w`의 마지막 사용 뒤에 `w`의 borrow가 끝났다. 그래서 `w.q = &a[0]` 뒤
  `a << 3`이 통과했고, `g.p.?.q.*`가 놓인 버퍼를 읽는다. 바뀌기 전 CLI에서도 같았다. 고친 것은 셋이다.
  - `isPointedInto`가 `parent_local`이 없는 지역 변수를 통째로 건너뛰었다. 이제 자리 항목(`borrow_places`)은
    `parent_local`과 상관없이 본다.
  - `?&W`로 감싼 `&w`는 결과의 `parent_local`이 뿌리 주인(`y`)이라 대여가 `g → y`로 적힌다. 자리 항목(`w`)은 대기
    목록으로 적히지만, `k.p = &g`처럼 뿌리 지역 변수(`g`)를 빌린 값은 자리가 아니라 대여(`borrow_loans`)로만 남는다.
    그래서 `isPointedInto`가 대여의 주인(과 그 `borrow_via` 사슬)도 본다.
  - `unbindBorrowLocal`이 `parent_local`이 없는 지역 변수에서도 `borrow_places`를 끈다. 끝난 지역 변수의 표시가 남아
    오탐을 내지 않게 하려는 것이다.
- 확인: 저장소의 `.cy` 전부를 변경 전 · 후 CLI로 돌려 첫 오류 줄과 종료 코드를 비교했다. 테스트
  `memory/borrow_last_use_place.cy`에 두 꼴(`scope` 인자 호출, `scope` 없는 `&&self` 호출)을 넣었다. 오류 테스트는
  `borrow_last_use_place_late_error` · `borrow_last_use_place_late_call_error` ·
  `borrow_last_use_place_late_chain_error`다.

### span `[&]T`를 거친 쓰기 (2026-11-27, F-221)

- 사용자 질문("`[&]T` 원소 쓰기가 되는지 확인해줘")의 탐침에서 찾았다. R6은 `&T` · `&[]T`를 거친 관리형 값의 대입과 `&&`
  생성을 막지만, span을 거친 자리는 보지 않았다. `xs [&][]int`에서 `xs[0] = {7}`, `xs[0].append(1)`, `&&xs[0]`이
  통과했고, `lists[0].span()`을 함께 받은 함수가 놓인 버퍼를 읽었다(Debug에서 `0xaaaa...`).
- 원인은 쓰는 길마다 달랐다.
  - 원소 대입은 컨테이너(`Span` 지역 변수)를 `checkWriteAccess`에 넘기는데, `Span`은 구조체라 borrow로 보이지 않았다.
  - 원소 자리는 `Span.@index_addr`의 raw 포인터(`Ptr[T]`)다. 그래서 `placeThroughShared`에서 호출을 다루는 분기가 borrow
    반환이 아니라고 보고 멈췄다.
  - `&&` 수신자 메서드는 raw 포인터에서 `&&T`를 만드는 분기(`*T -> &>T`, `sema_func`)를 타서 검사를 건너뛰었다.
- 고침:
  - `placeThroughShared`가 `Span` 타입의 자리와 span 수신자의 `@index_addr` 결과를 shared borrow를 거친 자리로 본다.
  - `*T -> &>T` 분기가 `checkExclusiveReceiver`로 같은 검사를 한다.
  - `sema_ex_borrow2`는 주인 지역 변수를 찾기 전에 검사한다(전에는 span 원소의 `&&xs[0]`이 'Expected parent
    local.'이었다).
  - span일 때 문구는 'Cannot replace a managed value through a span `[&]T`, which is a shared borrow of its elements.
    Take the slice as `&&[]T`.'다(`[&&]T`는 없다).
- 관리형이 아닌 원소(`int`, 그런 필드만 가진 구조체)는 전처럼 span으로 제자리에 쓴다. `&T`의 필드 규칙과 같다.
- 테스트는 `memory/span_write.cy`와 `span_assign_managed_error` · `span_ex_receiver_error` ·
  `span_ex_borrow_elem_error`다. 매뉴얼은 "Passing a slice to a function." 절에 적었다(네 꼴의 표와 예).

### 루프 back-edge로 넘어가는 다른 주인의 빌림 (2026-12-13, N-46)

- N-42(`scope` 함수가 다른 참조 너머의 borrow를 지역 변수를 거쳐 돌려주던 구멍)의 리뷰에서 찾았다. 검사기는 루프 본문을
  루프 시작 때의 borrow 상태로 한 번만 지난다. 루프 앞에 선언한 지역 변수가 본문에서 다른 주인의 borrow를
  받으면(`t = &s2[0]`) 다음 반복은 그 borrow를 든 채 시작하는데, 검사기는 이를 보지 못한다.
  - `q = t; t = &s2[0]` 뒤 루프 밖 `s2 = {...}`가 통과해 `q`가 해제된 버퍼를 읽었다.
  - `scope` 함수는 같은 꼴로 함수 지역 변수의 borrow를 돌려줬다.
  - N-42의 깊은 비트(`checkLoopDeep`)와 같은 뿌리다.
- 검토한 안 둘을 버리고 거부 규칙을 택했다. 고정점 검사는 중간 IR 계획의 4단계로 남긴다(`project_mid_ir.md`,
  2026-12-14).
  - 본문을 고정점까지 두 번 검사: sema가 IR을 내므로 되풀이할 수 없다.
  - 루프 안 복사 간선을 적어 새 주인을 퍼뜨리기: 이미 지난 쓰기 검사를 되돌릴 수 없다.
- 규칙(`sema_borrow.checkLoopOwners`): 대입(`sema_assign`의 `set_local`)과 필드 저장(`addFieldBorrowLoan`) 뒤에, 루프 앞
  지역 변수가 전에 없던 borrow(뿌리 주인 · 필드 · exclusive, `HeldOwner.field`)를 얻었으면 둘러싼 루프마다 본다.
  - 루프에 그 지역 변수의 이름이 또 나오면(대입 문장을 포함해 두 번 이상, 또는 다른 지역 변수가 그 안을 가리킴) 오류다.
    앞 문장이 복사하거나 읽는다.
  - 루프에서 대입 식 밖에 새 주인의 이름이 나오면 오류다. 앞 문장이 주인을 바꿀 수 있다(`if i == 1: s2 = {...}`). 바깥
    문장의 숨은 지역 변수(`for ys |&y|`의 `_iterable`)가 빌린 주인은 루프 안에서 바뀔 수 없어 예외다.
  - 이름은 텍스트로 센다. 주석, 문자열의 글자 부분(보간 `%{}`은 셈), 리터럴 필드 이름(`P{hit: 1}`)은 빼고
    센다(`codeText`, `isLiteralFieldName`).
- 2026-12-13 세션 3 완화(`loopKeepsHeldBorrow`): `var prev ?&str = none; for xs |&x|: ...prev...; prev = x`를 받는다.
  조건은 셋이다.
  - 얻은 주인을 그 루프 밖의 숨은 지역 변수(`_iterable`, `heldByHidden`)가 루프 내내 빌린다. 주인이 루프 안에서 바뀌지
    않는다는 뜻이다.
  - 루프에 borrow를 담을 수 있는(`borrow_only`) 다른 루프 앞 지역 변수나 매개변수의 이름이 나오지 않고, 무엇도 그 지역
    변수 안을 가리키지 않는다. 첫 패스가 못 본 borrow를 넘기는 곳(`keep = prev`, `set(&&w, prev)`)이 없다는 뜻이다.
  - `scope` 함수에서는 주인이 `scope` 매개변수다.
- 이 완화에는 한계가 있다. 대입 대상이 필드(`written != id`)면 완화하지 않는다. 바깥 루프에는 안쪽 루프의 `_iterable`이
  해당하지 않아 오류가 남는다. 시험은 `borrow_loop_prev_held`, `borrow_loop_prev_other_local_error`다.
- 2026-12-13 세션 3 완화(`followedByBreak`): 대입 문장의 다음 코드 줄이 같은 들여쓰기의 `break`면 가장 안쪽 루프는 보지
  않는다. 다음 반복이 없기 때문이다. 바깥 루프는 그대로 본다. `break`는 `switch` 안에서도 루프를 끝낸다. 텍스트 판정이라
  한 줄에 쓴 꼴(`if c: t = x; break`)은 받지 않는다(안전 쪽). 시험은 `borrow_loop_gain_break`,
  `borrow_loop_gain_break_outer_error`다.
- 남은 오탐(안전 쪽): `for 0..ys.len() |i|: ... hit = &ys[i]`(헤더에 `ys`의 이름이 나온다), 분기 하나만 다음 반복으로
  가는 경우.
- 확인: 저장소 `.cy` 1639개를 HEAD와 비교하니 바뀐 것은 새 시험뿐이다. 시험은 `memory/borrow_loop_gain*.cy` 9개다. Fable
  리뷰가 찾은 두 구멍(앞 문장의 주인 쓰기, 같은 주인의 다른 필드)과 오탐 둘(주석 · 문자열, 필드 이름)을 반영했다.
