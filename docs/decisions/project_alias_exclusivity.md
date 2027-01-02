# 전역 · `^` 뒤 자리의 빌림을 실행 시간에 검사한다 (2026-12-04)

상태: 결정(사용자, 2026-12-04, "실행 시간 배타성 검사"). 구현됨(2026-12-04, `src/sema_alias.zig`).

아래 절은 날짜순 기록이고, 각 절의 '남은 것'은 그날의 상태다. 지금 열린 구멍은 등록부
`docs/study/10-findings-register.md`의 '빌림의 열린 구멍' 절에서 관리한다. 안전 쪽 오탐은 "마감 판정" 절에 있다.

## 구멍

전역 변수나 참조(`^T`) 뒤의 자리를 빌려 넘기면, 부른 쪽 코드가 다른 이름(전역 변수, 같은 객체를 가리키는 다른 `^`)으로
그 값을 바꿀 수 있다. 그러면 borrow가 해제된 메모리를 가리킨다. borrow 검사기는 지역 변수만
센다(`project_borrow_model.md` R6 "`^T` 참조 뒤의 값은 세지 않는다"). 전역 변수의 `&&` 수신자만 꺼내
두기(`sema_move.takeGlobal`)로 막혀 있었다.

```cy
global g ^H = ^H{xs: {'a', 'b'}}
fn bump():
    g.xs = {}
h := g
for h.xs |x|:      -- `h.xs`를 빌린 채
    bump()         -- 다른 이름 `g`로 `xs`를 바꾼다
    print(x)       -- 해제된 원소
```

같은 꼴이 더 있다.

- `f(&g)`에서 `f`가 `g = {}`를 한다.
- `print(h.m)`에서 원소의 `text()`가 `g.m[k] = v`를 한다(재해시).
- `h.show()`(`&` 수신자) 안에서 전역 별칭으로 필드를 교체한다.

Data Structures 리뷰가 `print`의 `#[view]`로 찾았고(`project_print_view.md`), `&`로는 원래 닿았다.

## 비교

- Swift(SE-0176 "Enforce Exclusive Access to Memory", Swift 5): 지역 변수와 값 타입은 정적으로, 전역 변수 · 클래스 속성
  · 탈출 클로저 캡처는 동적으로 검사한다. 접근(read · modify)의 시작과 끝을 런타임 표에 적고, 겹치는 접근 가운데
  하나라도 modify면 'Simultaneous accesses to 0x..., but modification requires exclusive access'로 멈춘다. read끼리는
  된다. 최적화가 접근이 지역 변수에 머문다고 증명하면 표를 건너뛴다.
- Rust: `static mut`은 `unsafe`다. 공유 소유(`Rc<T>`)에서 바꾸려면 `RefCell<T>`를 쓰고, `borrow()` · `borrow_mut()`이
  런타임 계수로 겹침을 막는다('already borrowed: BorrowMutError' panic). borrow가 끝나면 계수가 내려간다(guard의
  `Drop`).
- Python · Go: 참조 의미와 GC라 해제된 메모리는 없다. 순회 중에 바꾸면 Python은 dict만 'dictionary changed size during
  iteration'으로 멈추고(런타임 검사), Go는 순서가 정의되지 않는다.
- Zig: 검사가 없다(안전 모드에서도 별칭 변경은 잡지 않는다).

Cyber의 `^T`는 Swift 클래스와, 전역 변수는 Swift 전역 변수와 같은 자리다. Rust식 `RefCell`은 타입을 바꿔야 해서 기존
코드를 모두 고쳐야 한다. Swift식은 표면을 바꾸지 않는다.

## 결정

1. borrow 표: 스레드마다 `(주소, 크기, id)` 목록을 둔다. 지역 변수만 거치는 코드는 표를 건드리지 않는다.
2. 표에 적는 자리(borrow): 전역 변수 안이거나 `^` · 포인터를 거쳐 닿는 자리(`placeReachedByAlias`)를 다음 동안 적는다.
   - 호출 인자로 빌려 넘길 때(`&`, `&&`, `#[view]`, 수신자). 스크립트 코드를 부르지 않는 builtin 호출은 뺀다.
   - `for`가 순회하는 동안.

   적는 것은 그 자리의 가장 바깥 그릇이다(`h.m[k]`면 `h.m`). 맵 · 리스트의 원소는 그릇이 커지거나 줄면 옮겨지기
   때문이다. 표의 줄은 숨은 지역 변수 `BorrowMark`가 갖고, 그 소멸자가 지운다. 그래서 `return` · `break` · 오류 ·
   취소에서도 지워진다. 마지막 `^` 대상은 숨은 지역 변수가 붙잡으므로(retain), 그 `^`를 다른 값으로 바꿔도 객체가 살아
   있다.
3. 검사하는 자리(쓰기): 전역 변수 안이거나 `^` 뒤의 관리형 값을 바꾸거나 옮기는 곳이다. 대입(`g = v`, `h.m = v`,
   `h.m[k] = v`)과 `&&` 수신자의 꺼내 두기(`g.append(v)`, `h.xs.append(v)`)가 그렇다. 표가 비어 있으면 바로 지나간다.
   겹치면 panic한다: 'Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory,
   because the borrow would point to freed memory. ...'.
4. 단위는 주소 범위다. `h.a`를 빌린 채 `h.b`를 바꾸는 것은 된다(Swift의 속성 단위와 같다).

## 버린 안

- 정적 오류: 전역 변수 · `^` 자리를, 스크립트를 부르는 호출에 빌려 넘기면 오류로 한다. 메서드 수신자(`node.find(k)`)와
  `for`까지 막아야 닫히는데, 그러면 `^` 객체의 메서드를 거의 못 부른다.
- `print` · `#[view]`만 정적 오류: `#[view]`가 연 길만 닫고 `&` · `for` · 수신자는 남는다. 사용자가 고를 우회도 없다(`^`
  필드는 옮길 수 없다).

## 구현

- 표는 `Thread.borrow_marks`이고, `builtins/core.zig`의 `@borrow_push` · `@borrow_pop` · `@borrow_check`가 다룬다. 숨은
  지역 변수의 타입은 `core.cy` 끝의 `BorrowMark_`다(소멸자가 pop). core.cy 끝에 둔 것은 테스트가 core의 줄 번호를 적어
  두기 때문이다. 2026-12-25부터 겹침이 없을 때 표시하고 지우는 일은 VM 명령 `borrow_mark` · `borrow_mark_dyn` ·
  `borrow_end`가 한다(`project_vm_fast_calls.md`).
- 표에 적는 자리는 `sema_alias.anchorOf`가 잎에서 뿌리로 걸으며 찾는다.
  - 리스트 · 맵 원소(`@index_addr(&c, k).*`)를 만나면 그릇 `c`로 바꾼다.
  - 포인터를 지나면(필드의 수신자가 포인터, 포인터의 `deref`) 거기서 멈춘다.
  - 뿌리가 전역 변수나 캡처면 그 자리다.
  - 포인터를 지나지 않고 지역 변수에서 끝나면 검사하지 않는다.
  - borrow를 지나면 빌려준 쪽이 이미 적었다고 보고 건너뛴다.
- 마지막 포인터가 지역 변수가 아니면 숨은 `_ref` 지역 변수에 한 번 계산해 담는다(`^T`는 복사해 붙잡음). 그래야 자리를
  다시 읽을 수 있다.
- 호출은 `matchFuncSig` · `matchGenericFuncRt`가 인자를 맞춘 뒤 `markCallArgs`가 표시한다. 부를 함수는
  `Chunk.match_callee`로 받는다(함수 값이면 null).
  - 스크립트 코드를 부르지 않는 builtin(템플릿 인스턴스가 아니고 함수 값 · trait 인자도 없음)이면 shared borrow는 적지
    않고, `&&`는 쓰기로 검사한다(`h.xs.append(v)`).
  - 호출식을 만든 곳(`endCallMarks`)이 결과를 숨은 지역 변수로 옮긴 뒤 표시를 지운다. 그래서 `g.xs = plus(&g.xs)`가
    된다. borrow를 돌려주는 호출의 표시는 문장 끝까지 둔다.
- 포인터를 borrow로 넘긴 인자(`h.walk()`의 `&H` 수신자, `^T`나 `*T`를 `&T` 매개변수에)는 매개변수 타입으로 알아보고 그
  대상 전체(`h.*`)를 적는다. 그래서 `&` 메서드 안에서 다른 이름으로 같은 객체의 관리형 필드를 바꾸면 panic한다.
- 호출의 표시는 인자 배열을 열쇠로 `Chunk.call_marks`에 쌓는다. 호출을 분석하는 사이에 다른 호출이 분석될 수 있어(취소
  pad의 소멸자) 목록을 비우지 않고 열쇠로 찾는다. 맞췄지만 만들지 않은 호출의 표시는 문장 끝까지 간다.
- `for`는 `_iterable` 앞에 블록이 끝날 때까지 가는 표시를 둔다. `^T`를 도는 `for l |x|`는 `_iterable` 뒤에 그 대상을
  표시한다.
- 쓰기를 검사하는 곳은 필드 대입 · 전역 변수 대입 · `@index_addr` 대입 · `p.* = v`의 관리형 값과, 전역 변수의 꺼내
  두기(`takeGlobal`)다.
- 비용: `^` borrow가 몰린 micro bench(`n.sum()` · `G.sum()` · `n.xs = ...` 3백만 번)에서 ReleaseFast 약 9%다.

## 남은 구멍

- (2026-12-13 고침, N-43 세션 1 절의 '조건 오탐') borrow를 돌려주는 호출의 표시는 문장 끝까지 간다.
  `if first(&g.xs).* == 1: g.xs = {}`처럼 조건식에 있으면 본문의 대입이 panic한다(안전한 쪽의 오탐, Fable 리뷰
  2026-12-04). 값을 지역 변수에 먼저 읽으면 된다.
- (2026-12-09 아래 "지역에 담은 빌림"에서 고침) 지역 변수에 담은 borrow(`r := &h.xs`)와 `scope` 함수가 돌려준 borrow는
  그 문장 동안만 적혔다(findings N-1).
- (2026-12-08 N-5, 2026-12-23 N-142에서 고침) 스크립트 코드를 부르지 않는다고 본 builtin 메서드도 원소 타입의
  `@deinit`이나 사용자 `hash` · `==`를 부를 수 있다(`sema_move.mayRunScript`와 같은 가정).
- 멈춘 generator · fiber가 가진 표시도 문구는 "a call or a loop up the stack"이다. 판정은 맞다.

## 지역에 담은 빌림 (2026-12-09, findings N-1)

사용자 결정(2026-12-09, "1안으로 진행해"): 지역 변수에 담은 borrow의 표시를 마지막 사용까지 둔다. 정적 거절(`^` 뒤
자리의 borrow를 지역 변수에 담지 못하게)은 너무 많은 코드를 막아서 버렸다.

구멍은 이렇다. `a := ^Array[int]{...}; b := a; r := &a.*[0]` 뒤 `b.* << i`를 되풀이하면 `r.*`가 해제된 버퍼를
읽었다(종료 0, 쓰레기 값). 원소가 `str`이면 호스트가 abort했다(06장 `17_alias_direct.cy`). 전역 변수 자리의 borrow를
지역 변수에 담는 것은 이미 정적 오류였다('`&G[0]` borrows into a list or a map that a global holds, ...').

- 기록: 문장이 borrow를 지역 변수에 담으면 `Chunk.alias_pending`에 대상 지역 변수 · 정적 주인 · init IR을 적는다. 담는
  문장은 선언, 지역 변수 대입, 필드 대입 `addFieldBorrowLoan`, 다중 대입의 `_multi`, `scope` 인자를 `&&` 매개변수에 넣는
  호출이다.
- 표시: `semaStmt`가 끝날 때(`sema_alias.endStmtHolds`) init IR에서 빌린 자리를 모은다. `&p`, `scope` 호출의 수신자,
  구조체 리터럴 · `init_case` · `lift`의 안을 본다. 자리의 anchor(`anchorOf`와 같은 규칙)를 찾아 경로를 복제하고, 문장
  뒤 같은 블록에 숨은 `_ref` · `_mark` 지역 변수를 선언한다(`BorrowMark_`, `@borrow_push`의 `local=true`). 경로에는 필드
  · `.*` · `.?`(`unwrap_nz`) · 살아 있는 지역 변수만 올 수 있어 다시 읽어도 같은 자리다. 마지막 참조를 `_ref`로 복사해
  붙잡는 것은 호출 표시와 같다.
- 끝: 정적 검사가 그 borrow를 세는 주인 지역 변수(`parent_local`)를 열쇠로 한다(`AliasHold`). 문장마다 비어휘적 lifetime
  처리(`sema_stmt.endBorrowsAfter`) 뒤에 `endFreeHolds`가 돈다. 현재 블록의 표시 가운데, 주인을 빌린 지역
  변수(`active_borrows` · `active_ex_borrows` · `borrow_loans`)가 없어진 것을 소멸시킨다. 그래서 복사(`r2 := r`) ·
  컨테이너(`W{p: r}`) · 대여도 정적 계수가 덮는다. 아니면 블록 끝의 지역 변수 정리가 지운다.
- 바깥 블록의 지역 변수가 안쪽 블록에서 그런 borrow를 받으면(`if c: r = &a.*[1]`, `out = r`, `w.p = &a.*[0]`) 표시가
  먼저 끝나므로 컴파일 오류다(`checkHoldOutlives`). 경로를 다시 읽을 수 없어도(`&hs[0].xs[0]`) 컴파일 오류다.
- 문구: 'Cannot change `b.*` while a local borrows `a.*[0]`, which shares its memory, because the borrow would point to
  freed memory. Change it after the last use of that local.' exclusive borrow가 겹치면 'Cannot borrow `x` exclusively
  while a local borrows ...'.
- 함께 고친 정적 구멍: zero union 옵션(`?^H`)의 `.?`(`semaUnwrapOption`)이 결과에 주인을 적지 않아
  `g := &h.next.?.xs[0]` 뒤 `h.next = none`이 통과했다. 다른 분기처럼 `parent_local`을 잇는다.
- 비용: 표시는 anchor가 포인터를 지날 때만 생긴다. 지역 변수만 거치는 코드는 그대로다.
- 확인: 저장소의 `.cy` 1463개를 변경 전 · 후 CLI로 컴파일해 첫 오류 줄을 비교했다. 달라진 것은 새 오류 테스트 셋이다.
  테스트는 `memory/alias_local_borrow.cy`(되는 꼴), `alias_local_borrow_panic` · `alias_local_container_panic` ·
  `alias_local_scope_panic` · `alias_local_multi_panic` · `alias_local_outer_error` · `alias_local_index_error` ·
  `borrow_unwrap_ref_error`다.
- Fable 리뷰(2026-12-09) 반영:
  - 호출 인자가 `holdPointer`로 숨은 `_ref`에 옮긴 포인터(`first(&self.h.xs)`)를 문장 뒤에 읽던 오탐을 고쳤다. 옮긴
    자리를 `Chunk.alias_ptr_subst`에 적고, 경로를 다시 읽을 때 원래 식을 읽는다. 포인터가 아닌 옵션의
    언랩(`unwrap_addr`)도 복제한다.
  - 바깥 블록 검사가 주인만 비교해 바깥 블록의 표시에서 온 borrow(`r = w.p`)도 거절하던 오탐을 고쳤다. 표시마다 그것을
    가진 지역 변수를 적고(`Chunk.alias_holders`, 복사한 변수는 원본의 표시를 이어받음), 이 문장이 만든 표시와 출처 지역
    변수의 표시만 본다.
  - `if` 식 · `switch` 식 · `?else`가 주는 borrow는 값이 숨은 지역 변수에서 읽혀 자리가 보이지 않을 수 있다. 그러면 그
    문장이 쓴 포인터 뒤 자리의 borrow(`&p`, `Chunk.alias_created`)를 모두 표시한다.
  - 람다가 캡처한 `^T`를 거친 borrow는 정적 주인이 없다. 그 borrow를 가진 지역 변수(holder)의 비어휘적
    끝(`borrow_ended`)까지 표시한다(holder가 없으면 블록 끝).
  - 같은 문장의 뒤쪽 호출이나 대입이 표시 전에 자리를 바꾸는 꼴(`r, k := &h.xs[0], grow(h2)`,
    `r, h2.xs = &h.xs[0], {}`)을 막았다. borrow(`CreatedBorrow`)를 만든 뒤 같은 함수에서 스크립트를 부를 수 있는
    호출이나 `checkWrite`(builtin `&&` 호출 · 대입)가 오면 `later`를 켜고, 그 borrow가 지역 변수에 담기면 컴파일 오류를
    낸다. 그 borrow를 인자로 받는 호출은 그동안 표시하므로 `later`를 끈다.
  - 호출 인자의 자리는 원래 다른 인자 뒤에 계산한다(F-260). `scope`가 아닌 매개변수에 넘긴 borrow(`arg_only`)는 `if`
    식의 대체 표시에서 뺀다. 람다 본문의 borrow는 함수 깊이(`proc`)로 거른다.
  - 2차 Fable 리뷰(같은 날)가 넷을 더 찾았다. 다중 대입의 다른 쌍의 대입, 문장 안 람다 본문의 borrow를 바깥 문장이 집어
    난 VM 크래시, 넘기기만 한 인자 borrow의 표시, 캡처 borrow가 블록 끝까지 가던 오탐이다. 모두 위 규칙으로 고쳤다.
    `^Node` 커서 루프(`cur = &cur.next.?.*`)는 바깥 블록 규칙에 걸리므로 `var cur ^Node`로 쓴다(문구에 안내).
  - `if` · `while` 머리의 호출이 borrow를 지역 변수에 넣는 꼴(`if set(&&w, &a.*[0]):`)은 표시가 본문 뒤에 생기므로
    컴파일 오류다.
  - 다중 대입의 `_multi`를 거친 borrow는, 받는 지역 변수가 `_multi`가 받은 식에서 자리와 출처를 찾는다. 한 문장의 같은
    borrow는 한 번만 표시한다(`&&`이면 스스로와 겹친다).
  - 실패한 오버로드 후보가 남긴 기록은 후보를 버릴 때 지운다.
  - 전부터 있던 정적 구멍도 고쳤다. 안쪽 블록에서 바깥 borrow 지역 변수를 다시 대입하면(`if c: r = &x`) 옛 주인의 계수가
    풀렸다. 이제 옛 주인을 대여로 남긴다(`sema_borrow.heldOwners` · `addLoans`).
- 남은 것: 표시는 문장 단위로 끝난다(비어휘적 lifetime과 같은 단위).
- `hr := &h; r := &hr.xs[0]`의 컴파일러 panic(findings N-10, 2026-12-09 고침): 참조가 두 겹 이상인 값의 멤버 접근 · 필드
  대입 · 메서드 호출은 한 겹 남을 때까지 `.*`를 넣는다(`sema_expr.derefToOneRef`, 사용자 결정: 컴파일 오류 대신 Rust식
  자동 풀기). 명시적 `hr.*.xs[0]`과 같은 IR이라 borrow 검사와 실행 시간 표시도 같다. 메서드는 원래 타입에서 먼저 찾고
  없을 때만 푼다.

## `scope` 함수가 돌려준 빌림 (2026-12-09, findings N-11 · N-12)

사용자 결정(2026-12-09, "혼합: 호출자 표시 + callee 오류"): 호출자는 `scope` 인자가 가리키는 `^` 하나까지 표시하고,
`scope` 함수는 그보다 깊은 `^` 너머 자리를 돌려주지 못한다. 대안 둘은 버렸다. "callee 오류만"은 `&^T` 매개변수도 막는다.
"호출자 표시만"은 구조체 필드의 `^`와 두 번째 `^`가 구멍으로 남는다.

- 구멍: 호출자는 `scope` 호출이 빌린 자리를 `&p`의 `p`로만 알았다(`scopeReceiver`).
  - `h.first()`(`h ^H`)는 인자가 포인터 값이라 자리를 놓쳤다(N-11).
  - `first(&h)`(`scope hr &^H`)는 자리 `h`가 지역 변수라 표시가 없는데 callee가 `hr.*` 너머를 돌려줬다(N-12).
- 호출자: `scopeReceiver`가 `^T` 값 인자는 `h.*`를, `&p`의 `p`가 `^T`이면 `p`와 함께 `p.*`(`target`)를 준다. 지역 변수에
  담은 borrow(`collectPlaces`)와 호출 인자로 넘긴 `scope` 결과(`markCallArgs`)에 모두 적용한다. 다시 읽을 수 있는
  경로(`plainPath`)만 준다.
- callee: `checkReturnOwners` 끝의 `checkReturnHops`가 돌려주는 값의 자리 경로에서 `^`를 지나는 곳을 찾는다(`deepRef` ·
  `deepPlace`). `scope` 매개변수 자체 또는 그 대상(`hr.*`)이 아니면 컴파일 오류다.
  - 안쪽 `scope` 호출은 그 인자 자리와, 매개변수가 `&^T`이면 그 `^`까지 본다.
  - 지역 변수는 N-1 표시(지역 변수에 담은 borrow의 표시)를 만들 때 같은 검사로 `AliasHold.deep`을 적고, 돌려주는 지역
    변수(복사 포함, `alias_holders`)의 표시를 본다.
  - 호출 표시가 숨은 `_ref`로 옮긴 포인터는 `alias_ptr_subst`로 원래 식을 본다.
- 막히는 꼴: 연결 구조를 따라간 borrow 반환(`&self.head.?.next.?.val`), `^` 필드를 거친 메서드 결과(`w.h.first()`). 대신
  `^Node`를 돌려주고 호출자에서 빌린다.
- `if` · `switch` 식 · `?else`가 문장의 지역 변수(`_temp`)에서 주는 borrow는 그 문장이 쓴 `^` 뒤 자리의
  borrow(`alias_created`, `deepCreated`)를 모두 본다. 분기 안의 `scope` 호출 결과(`if c: hr.next.?.first() else ...`)는
  보지 못한다(남은 구멍).
- 기존 동작: `return hr.*`(`-> scope &H`)는 'Cannot tell which value the returned borrow points into.' 오류다.
- Fable 리뷰(2026-12-09) 반영:
  - 구조체에 담은 `^T` 복사(`It{w: self, cur: self.h}`)는 borrow가 아니다(`deepRef`의 `lent`).
  - `scope` 매개변수를 복사한 borrow 지역 변수(`hr2 := hr`, 표시 없음)는 매개변수처럼 본다.
  - 따라갈 깊이(16)를 넘으면 오류다.
  - borrow 매개변수에 넘긴 `scope` 호출 결과(`take(first(&h), h)`)도 그 호출의 자리와 target을 표시한다.
  - 남은 꼴은 findings N-16이다(callee 쪽 지역 변수 필드 · 옵션 · 바인딩, 호출자 쪽 `&^H` 값 인자 · 중첩 호출 · 원소 ·
    trait · `if` 식).
  - 흐름을 보지 않아 `r := &hr.next.?.xs[0]` 뒤 `r = &hr.xs[0]; return r`도 거절된다(2026-12-13 N-42에서 고침).
- `concurrency/fiber_await.cy`의 "wait_any 목록이 fiber가 멈춘 사이 사라져도 됨" 사례는 `box.span()`의 수신자가 이제
  표시되어 panic한다(명시 `box.*.span()`은 전부터 panic). `fiber_await_list_change_panic.cy`로 옮겼다.

## `scope` 호출이 돌려준 빌림의 남은 꼴 (2026-12-09, findings N-16 호출자 쪽)

사용자: "N-16 호출자 쪽". N-11 · N-12 리뷰가 남긴 호출자 쪽 구멍을 같은 방식으로 막았다. 자리를 다시 읽을 수 있으면
표시하고, 못 읽으면 컴파일 오류로 한다.

- `scopeReceiver`: borrow 인자의 자식이 `^T`이면(`first(p)`, `p := &h` 또는 매개변수 `hr &^H`) `place`는 없고(빌려준
  쪽이 표시) `target`이 `arg.*.*`다.
  - `plainPath`는 지역 변수 · 상수 인덱스의 원소(`@index_addr(&hs, 0).*`)도 받는다. 표시할 때 `holdPointer`가 `^`를 숨은
    `_ref`에 한 번 읽어 담으므로 인덱스는 한 번 더 평가된다(지역 변수 · 상수라 부작용 없음).
  - 지역 변수가 담으면 `holdPlace`가 경로를 문장 뒤에 다시 읽어야 해서 원소는 기존 규칙대로 오류다.
- `^`가 호출 결과면(`first(href(&w))`) `unheld`다. 표시가 필요한 곳(지역 변수가 담음, 실행 코드를 부를 수 있는 호출의
  인자)만 `reportUnheldRef` 오류다. `print(first(href(&w)).*)`처럼 표시가 필요 없으면 통과한다.
- `if` · `switch` 식 · `?else`의 분기 값인 `scope` 호출은 `sema_borrow.joinBranchOwner`에서 `noteBranchValue`가
  `alias_created`에 적는다. `keptPlaces`의 대체 경로와 callee의 `deepCreated`가 이것을 본다.
  - 처음엔 모든 `scope` 호출을 `endCallMarks`에서 적었다. 그런데 지역 변수 대입이 borrow가 아닌 값에도
    `keepLocalBorrow`를 불러(`sum += log.*[i]`), 원소 읽기의 호출을 대체 경로가 집어 거짓 오류가 났다.
  - 컴파일러가 만든 raw 포인터를 거친 자리(`n?.name_ref()`의 `_chain`)는 지역 변수 자리라 적지 않는다(`refAnchored`).
- 캡처: `semaCaptureUnwrap`이 borrow 캡처에 `holdCapture`를 불러 본문 앞에서 바로 표시한다(`holdPending`, 머리의
  `alias_created`는 처음부터 본다). 주인 없는 hold라 캡처가 사는 동안, 즉 본문 끝까지 간다. 비어휘적 lifetime은 문장이
  선언한 지역 변수만 끝내고 캡처는 끝내지 않는다. 정적 검사도 같다(`if (?&str(&xs[0])) |r|: print(r); xs = {}`는 컴파일
  오류). `for`의 원소 캡처(`elem_of`)는 루프 표시가 맡아 제외한다.
- 곁에 막힌 callee 쪽: 분기 안 `scope` 호출(i19 · a4), `if o |v|` 바인딩(i12).
- 남은 꼴(findings N-16):
  - trait 객체 수신자(`d.fst()`). `call_trait`는 `scope` 정보가 없고 대상 크기를 정적으로 모른다.
  - callee 쪽 지역 구조체 변수의 필드 `b.p`(i2 · i15), 옵션 지역 변수 `o.?`(i11), `for ... |&x|` 바인딩(i17).
- 저장소 `.cy` 1472개의 컴파일 결과에서 바뀐 것은 없다.
- Fable 리뷰(2026-12-09) 반영:
  - 캡처 hold와 `deepCreated`가 둘러싼 문장 머리의 `alias_created`까지 보아 유효한 코드를 거부했다(안쪽 `if (...) |q|`의
    대체 경로, `if` 본문의 `return r`). 이제 `semaStmt`가 가장 안쪽 문장의 시작점을 `Chunk.alias_stmt_created`에 두고 둘
    다 거기서부터 본다.
  - `plainPath`가 모든 `deref(call)`을 인덱스로 보아 사용자 함수(`&href(&w).*`)를 두 번 평가했다. 이제 builtin 타입의
    `@index_addr`만 받고(`builtinIndex`), 그 밖은 `unheld`다.
- 리뷰가 찾은 남은 꼴(findings N-16):
  - 같은 문장 뒤쪽 호출(`r, k := first_of(&h), grow(h2)`, 분기 값도)은 `checkNoLaterCall`이 `scope` 호출을 모른다(기존).
  - 캡처나 지역 변수의 borrow를 바깥 `?&T` 지역 변수에 담으면(`out = r`) hold 밖으로 샌다(기존, `&T` 지역 변수는 오류).
  - 상수 아닌 인덱스 식(`first_of(&hs[i+1])`)은 호출 인자여도 오류인데 `hs[i+1].first()`는 통과한다(인자 `&p`를 숨은
    지역 변수에 한 번 담으면 풀린다).


### 같은 문장 뒤쪽 호출 · 바깥 `?&T` 지역 (2026-12-09, findings N-16 이어서)

사용자: HANDOFF "다음 제안" 이어서. 위 절이 남긴 두 건전성 구멍과, 리뷰가 찾은 같은 종류의 구멍을 막았다.

- 뒤쪽 호출: `checkNoLaterCall`은 `alias_created`의 `&p`만 알아 `r, k := first_of(&h), grow(h2)`를 놓쳤다. 이제
  `endCallMarks`가 `^` 뒤 자리를 빌리는 `scope` 호출을 `CreatedBorrow{call_only}`로 적는다(`noteScopeCall`, 조건은
  `noteBranchValue`와 같다). 자리 노드는 `ScopeReceiver.node`(`place_node`)라 `collectPlaces`가 낸 자리와 맞는다.
  `call_only`는 `later`에만 쓰고 대체 경로(`keptPlaces`, `deepCreated`)는 보지 않는다(처음 시도의 `sum += log.*[i]`
  오탐을 피함).
- 인자 순서: `scope` 호출 결과는 그 호출 때 만들어지고 뒤 인자가 그 뒤에 돈다. `&p` 인자 자체는 F-260대로 다른 인자 뒤에
  계산한다. 그래서 `noteCallOfCreated`가 인자마다 `laterIn`으로 그 안의 borrow 기록을 찾아 `later`면 컴파일 오류를 낸다.
  - 찾는 기록은 `scope` 호출, 분기 값(`noteBranchResult`), 인자가 만드는 값 안의 `&p`(`P{p: &h.xs[0]}`)다.
  - 구조체 리터럴 · 옵션 · 필드 · `.*` · `.?`와, 주소를 얻으려 옮긴 숨은 지역 변수(`(if (c) opt_of(&h) else none).?`)의
    초기값까지 따라간다.
  - borrow를 담지 않는 값(`xs.insert(xs[0], bump())`의 `xs[0]`)은 이미 읽었으니 보지 않는다. `&p` 인자의 경로는 그 안의
    호출만 본다(전역 변수를 take한 숨은 지역 변수는 값 자체).
  - callee가 builtin이어도 받은 borrow를 읽으므로 같다.
- 바깥 `?&T` 지역 변수: `checkHoldOutlives`가 출처 지역 변수를 `sourceLocal` 하나로 찾아, `?&T`의 `.init`(옵션 생성)이나
  구조체 리터럴에 든 지역 변수를 못 봤다. 이제 `sourceLocals`가 `.init` 인자까지 내려간다. 캡처를 담는 `w = W{p: r}`도
  같다. 분기 값(`out = if (c) r else r`)은 숨은 지역 변수에서 읽힌다. 그래서 문장의 분기가 준 출처 지역
  변수(`Chunk.alias_branch_srcs`, `joinBranchOwner`가 적음)를 모두 본다.
- 분기 격리(기존 오탐): 한 분기의 스크립트 호출이 다른 분기의 borrow에 `later`를 켜
  `r := if (c) &h.xs[0] else first_of(&h)`가 오류였다(HEAD에서도). 이제 `if` 식 else, `?else` · `!else` 기본값, `switch`
  case마다 앞 분기들의 `later`를 저장했다 되돌린다(`saveSiblingLater` · `restoreSiblingLater`).
  - `if`는 조건 뒤부터 센다.
  - `?else` · `!else`는 옵션 식 시작부터 센다. 다만 옵션 식이 borrow를 지역 변수에
    담았으면(`set(&&b, &h.xs[0]) ?else grow(h2)`) 기본값이 그 뒤에 돌므로 옵션 식 끝부터 센다(`siblingStart`, 리뷰가
    찾은 회귀).
  - 끝나지 않는 else 블록(`?else:`, `!else |e|:`)은 문장을 떠나므로 문장 시작(`alias_stmt_created`)부터 되돌린다.
- 분기 값 인자: `take(if (c) first_of(&h) else ..., grow(h2))`는 인자가 숨은 `_temp` 지역 변수이고, 분기 안 `&p`는
  F-260의 늦은 계산을 받지 못해 같은 구멍이었다. 이제 분기 식이 끝날 때 결과 읽기를 `call_only` · `branch_result`로
  적는다(`noteBranchResult`).
  - `branch_result`는 `checkNoLaterCall`의 AND에서 뺀다. 넣으면 분기 안에서 켜진 `later`를 늦게 만든 기록이 지우는
    회귀가 있었다(`w := if (c) P{p: &h.xs[0], k: grow(h2)} else ...`).
  - `!else |e|:` 블록(`semaUnwrapResElse`)은 결과 식 시작을 몰라 빠졌다(남은 꼴).
- 보수적인 것(기존 `&p` 규칙과 같음): 뒤쪽 인자나 같은 문장 뒤쪽 호출이 스크립트 함수면, 빌린 자리를 바꾸지 않아도
  오류다. `cmp(first_of(&h), first_of(&h2))`, `take(first_of(&h), pure(1))`도 거절된다(HEAD에서는 통과, 깨지는 변경).
  자리를 바꾸는지는 정적으로 알 수 없다(전역 변수 · `^`를 통해 바꿀 수 있다). 지역 변수에 먼저 담으면 된다. 사용자
  승인(2026-12-09, "추천대로 승인").
- 남은 꼴:
  - `r := ident(if (c) &h.xs[0] else first_of(&h))`는 `ident`가 분기 안 기록에 `later`를 켜 오탐이다(기존).
  - `alias_branch_srcs`는 문장 단위라 조건 안 분기 값도 출처로 잡는다. 그래서
    `out = if (take(if (c) r else r, 1) > 0) &x else &x`(안쪽 블록 `r`)는 오탐 오류다(HEAD는 통과). 분기 식마다 구간을
    잡으면 정밀해진다.
- 2차 Fable 리뷰 반영:
  - `&p` 인자 경로 안 분기 값(`&(if (c) first_of(&h) else ...).*`)은 `branch_result`만 노드로 대조한다.
  - `noteBranchValue`가 `alias_branch_srcs`에 자기 항목을 `appendSlice`했다. 재할당되면 해제된 버퍼를 읽고, 중첩마다 두
    배가 됐다. 이제 출처를 적을 때 숨은 지역 변수 대체를 타지 않는다(`sourceLocals2`의 `branches`).
- 오류 테스트: `alias_scope_later_call_error` · `alias_scope_later_arg_error` · `alias_branch_later_arg_error` ·
  `alias_struct_later_arg_error` · `alias_local_outer_option_error` · `alias_local_outer_capture_error` ·
  `alias_local_outer_branch_error` · `alias_else_kept_later_error`.
- `alias_scope_ref_ok`에는 되는 꼴을 넣었다(앞선 호출, 값 읽은 뒤 호출, 같은 블록 `?&T`, 분기 격리). Fable 리뷰의 재현
  70개는 panic이 없다.

## 참조 옵션의 payload 빌림 (2026-12-09, findings N-13 · N-17)

사용자: "N-13 진행해". `nx := &n.next.?`(`next ?^N`, zero union 옵션)가 'TODO: unwrap_nz' 오류이던 것을 고쳤다.

- 코드 생성: `bc_gen.genAddressOf2`의 `unwrap_nz` 분기가 옵션 자리의 주소를 구하고, 그 값을 읽어 `unwrap_nz`로 none을
  검사한 뒤 주소를 준다(zero union은 payload가 옵션 자신). 문구는 `n.next.?`와 같다.
- 실행 시간 표시: `anchorOf` · `findAnchor`가 `unwrap_nz`에서 멈춰 `&n.next.?`에 표시가 없었다. 그러면 `h2.next = none`
  뒤 `nx.v`가 null을 읽어 segfault가 난다. 이제 `.?`를 지나 옵션 자리(`n.next`)를 anchor로 삼는다. `&n.next.?.xs[0]`처럼
  `.?` 너머 `^`를 지나는 경로는 전처럼 그 `^`를 복사해 붙잡는다.
- 곁에 찾은 구멍(findings N-17, 기존): `^M` 값을 `&M` 매개변수로 넘기면 sema가 `bitcast`로 바꾼다. 그래서
  `markCallArgs`(호출 동안)와 `scopeReceiver`(결과를 지역 변수가 담은 동안)가 포인터 인자로 보지 못했다. 이제 둘 다
  `bitcast` 안의 `^`를 본다.
- Fable 리뷰 반영:
  - 전역 옵션의 payload(`r := &G.?`, `&GW.o.?`)는 `findAnchor`가 전역 변수에서 null이라 표시가 없어 `G = none` 뒤
    segfault가 났다. 전역 변수 자리의 borrow는 자리가 남아 안전하지만, `.?`를 지난 borrow는 그렇지 않다. 이제 `.?`를
    지나 전역 변수에 닿으면 anchor를 준다.
  - 소유하지 않는 값의 옵션(`?fn() -> int`)은 대입이 `checkWrite`를 부르지 않아 `&m.cb.?` 뒤 `h2.cb = none`이 VM null
    크래시를 냈다. 이제 zero union 옵션은 managed가 아니어도 필드 · 전역 변수 · `p.* =` 대입에서
    검사한다(`sema_assign.checkUnmanagedWrite`, 오른쪽을 숨은 지역 변수에 먼저 담음).
  - N-17의 남은 꼴: 변환을 지역 변수나 필드에 담으면(`var r &M = m`, `W{p: m}`) `collectPlaces`가 `bitcast`를 몰랐다.
    이제 안의 `^` 대상을 자리로 준다.
  - `refAnchored`에 `unwrap_nz` 분기를 더했다(일관성).
  - 남긴 기존 구멍(findings N-18): borrow를 감싼 값을 값 매개변수로 넘기면(`usew(W{p: &m.*})`, `usem(&m.*)` for `n ?&M`)
    호출 동안 표시가 없다. `markCallArgs`의 값 매개변수 분기가 `scopeReceiver`만 보기 때문이다.
- 테스트: `borrow_unwrap_ref_addr`, `borrow_unwrap_ref_addr_none_panic`, `alias_unwrap_ref_addr_panic`,
  `alias_unwrap_global_panic`, `alias_unwrap_fn_option_panic`, `alias_ref_conv_arg_panic`, `alias_ref_conv_local_panic`,
  `alias_scope_ref_conv_panic`. 저장소 `.cy`의 컴파일 결과에서 바뀐 것은 새 테스트뿐이다.

## 값 인자에 감싼 빌림 (2026-12-10, findings N-18)

- 문제: `markCallArgs`의 값 매개변수 분기가 `scope` 호출 결과만 표시했다. 그래서 구조체 리터럴(`usew(W{p: &m.*})`), 그
  안의 `^` 변환(`W{p: m}`), 옵션 매개변수(`n ?&M`에 `&m.*`)로 넘긴 borrow는 호출 동안 표시가 없었다. 호출 안에서 전역
  변수로 그 자리를 바꾸면 해제된 `str`을 읽었다.
- 결정: `sema_alias.wrappedPlaces`가 값 인자의 `.init` · `init_case` · `lift`를 평가 순서대로 걸어 `&p`, borrow로의 `^`
  변환, `scope` 호출의 자리를 모으고, 호출 동안 표시한다(`call_marks`). 실행 코드를 부를 수 없는 호출이면 건너뛴다.
- 표시는 마지막 `^`를 숨은 지역 변수에 먼저 읽는다(`holdPointer`). 값 안에서 그보다 앞선 부분이
  호출이면(`W2{k: swap(), p: &h.m.*}`) 읽는 순서가 바뀐다. 그러면 결과가 달라지거나(`&p`) 표시와 인자가 다른 객체를
  본다(변환). 이 꼴은 컴파일 오류 '`h.m.*` borrows a place behind a reference, but an earlier call in the same argument
  could change that reference. ...'다. 지역 변수의 `^`(`&m.*`)는 숨은 지역 변수가 필요 없어 괜찮다.
- 변환의 `^`가 호출 결과면(`W{p: getg()}`) 그 `^`를 숨은 지역 변수에 담고 인자가 그것을 읽는다(전에는 `plainPath`가
  아니면 조용히 버림).
- 분기 식 값을 인자로 넘기면(`usew(if (c) W{p: &m.*} else ...)`, `usem(if (c) &m.* else &m.*)`) 어느 분기가 돌았는지 몰라
  표시할 수 없다. 분기가 `^` 너머 자리를 빌렸으면 컴파일 오류 'An argument borrows `m.*` behind a reference through an
  `if` or `switch` expression, `?else` or `!else`. ...'다. 지역 변수에 먼저 담으면 지역 변수의 표시(`keptPlaces`)가
  맡는다.
  - 버린 안: 모든 분기의 자리를 호출 전에 다시 읽어 표시한다. 돌지 않은 분기의 `.?` · 인덱스가 panic할 수 있다.
- `collectPlaces`의 `bitcast`는 borrow 타입으로의 변환만 본다. `as[Ptr[M]] m`은 raw 포인터라 검사하지 않는다(리뷰 3).
- Fable 리뷰에서 위의 앞선 호출, 호출 결과 변환, 분기 식, raw 포인터를 반영했고, `script` 확인을 자리 모으기 앞으로
  옮겼다. 남긴 것은 findings N-19다(임시 값 필드 인자, 호출 결과 `^` 변환 누수, `pick(W{...})` · 구조체 뒤 인자 오탐).
- 테스트: `alias_wrapped_arg_panic`, `alias_wrapped_conv_arg_panic`, `alias_option_arg_panic`, `alias_wrapped_arg_ok`,
  `alias_wrapped_after_call_error`, `alias_branch_arg_error`, `alias_wrapped_conv_call_panic`. 저장소 `.cy`의 컴파일
  결과에서 바뀐 것은 새 테스트뿐이다.

## 임시 값 필드 인자와 호출 결과 `^` 변환 (2026-12-10, findings N-19)

- 임시 값 필드: `usem(W{p: &m.*}.p)`처럼 구조체 리터럴에서 읽은 필드를 넘기면 borrow 분기(`address_of` · 포인터 · `scope`
  호출)에 걸리지 않아 표시가 없었다. 이제 `sema_alias.tempFieldSlot`이 필드 읽기를 따라 리터럴의 그 필드 값 자리로 가고,
  `wrappedPlaces`가 그 값만 걷는다(다른 필드의 borrow는 표시하지 않는다). 앞 필드가 실행 코드를 부를 수 있으면
  `after_call`이다(N-18의 규칙).
- 메모리를 가진 리터럴은 `semaManage`가 숨은 `_temp` 지역 변수에 먼저 담는다. 필드는 그 변수의
  초기값(`declare_local.init`)을 따라간다(`hiddenLocalDecl`).
  - 거기서 `holdPointer`가 필요한 자리(`&h.m.*`, `W{p: h.m}`)는 컴파일 오류다. 숨은 지역 변수는 표시보다 먼저 선언되어 그
    초기값이 뒤에 선언되는 `_ref`를 읽을 수 없다. 표시가 경로를 다시 읽으면 사이의 문장이 참조를 바꿀 수 있다.
  - 지역 변수의 `^`(`&m.*`)는 괜찮다.
- 호출 결과 `^` 변환: `sema_lit`의 `^T` → `&T` 암묵 변환이 소유한 값(호출 결과)을 `bitcast`로 덮기만 하고 해제하지
  않았다(누수). 이제 `semaManage`로 문장 동안 숨은 지역 변수에 담고 borrow의 부모를 그 변수로 한다. `&getg().*`와 같은
  꼴이라, 지역 변수에 담으면 'Cannot assign to local ... shorter lifetime.'이다. 인자 자리는 그대로 된다.
- 오탐: `noteCallOfCreated`는 인자 자체가 `&p` · 호출 · 지역 변수일 때만 `later`를 지웠다. 그래서 구조체 리터럴 · 옵션 ·
  임시 값 필드 안의 borrow는 그 호출이 표시하는데도 `later`로 남았다(`r := pick(W{p: &m.*})`). 이제 `clearWrapped`가
  `wrappedPlaces`가 걷는 부분을 같이 지운다.
- 오탐이 아니라고 본 것: `usex(X{p: &&m.*}, rd(W{p: &m.*}))`의 뒤 인자 오류. 리터럴 안의 borrow는 리터럴을 만들 때 잡히고
  그 뒤에 `rd`가 돈다(N-16 규칙). 최상위 `exm(&&m.*, rd(...))`가 되는 것은 `&p`를 다른 인자 뒤에 잡기 때문이다(F-260).
- borrow 필드 너머 읽기: `semaField`가 수신자가 borrow나 포인터면 결과를 주소 있는 자리로 본다.
  - 전에는 임시 수신자(`W{p: &m.*}.p`) 너머 `.xs`가 주소 없는 값이 됐다. 그래서 `semaEnsureAddressable`이 retain 없이
    숨은 지역 변수에 복사하고 문장 끝에 놓았다(원본 해제).
  - 리터럴의 borrow 필드를 읽으면 리터럴을 문장 동안의 숨은 지역 변수에 담는다. 그 너머를 지역 변수에 담으면 'shorter
    lifetime' 오류다(`r := &W{p: &m.*}.p.xs[0]`, N-1 표시가 리터럴 안을 따라가지 못한다).
  - 그래서 `rdm(W{p: &G.*}.p)` 같은, 지역 변수가 아닌 `^` 경로는 위 `reportWrappedInLocal` 오류가 된다.
- 남긴 기존 구멍은 findings N-20이다. Fable 리뷰에서 다음을 반영했다.
  - 숨은 지역 변수 안 builtin `scope` 호출(`VS{sp: h.m.xs.span(), ...}.sp`)이 `holdPointer`로 선언 전 지역 변수를 읽던
    컴파일러 panic
  - 숨은 매개변수(`$self`)의 선언 없음
  - 위 borrow 필드 너머 읽기
- 테스트: `alias_wrapped_field_arg_panic`, `alias_wrapped_field_local_panic`, `alias_wrapped_field_error`,
  `alias_wrapped_field_after_call_error`, `alias_ref_conv_call_ok`, `alias_ref_conv_call_local_error`.

## 리터럴 너머 빌림의 남은 꼴과 `scope` 호출 중 참조 교체 (2026-12-10, findings N-20)

- 리터럴 너머: N-19의 `tempFieldSlot`(필드 읽기만)을 `tempSlot`으로 넓혔다. 값 자리에서 필드 · 상수
  인덱스(`[1]W{..}[0]`, `@index_addr`) · 옵션 풀기(`deref(unwrap_addr)`, `unwrap_nz`) · 숨은 지역 변수의 초기값을 따라
  리터럴의 그 부분으로 간다.
  - `lentTempSlot`은 `&p` 자리와 borrow 매개변수 값에서 두 가지를 찾는다. 하나는 리터럴 안의 자리다(`&W{..}` 수신자는
    리터럴 전체). 다른 하나는 리터럴이 든 borrow를 지나는 자리다(`&W{p: &m.*}.p.xs`는 `&m.*`).
  - 상수가 아닌 인덱스는 인덱스 부분에서 멈추고 컨테이너(리터럴 전체)로 올라가 모든 원소를 표시한다(덜 정밀하지만 안전).
- `scope` 메서드를 값으로 거친 꼴(`VS{..}.sp[..]`)은 `scopeValueBase`로 끝 인자를 찾아 `wrappedPlaces`에 넘긴다.
- 분기 값의 필드(`(if (c) W{..} else W{..}).p`)는 경로의 뿌리 지역 변수(`rootLocal`)에 `checkBranchArg`를 건다.
- `scope` 호출 중 참조 교체: 호출 동안 `_ref`가 옛 대상을 잡아 호출 안에서는 안전하다. 하지만 문장 끝에 `_ref`를 놓으면
  돌려준 borrow가 해제된 옛 대상을 가리켰고, `keptPlaces`는 경로를 다시 읽어 새 대상을 표시했다.
  - 고른 안: `scope` 매개변수의 인자는 마지막 홉의 참조 자체(`h.m`, `G`, `lastHopRef`)도 호출 동안 표시한다(`markArg`).
    callee가 그 참조를 바꾸면 panic한다. 결과를 지역 변수에 담지 않는 꼴(`idswap(&h.m.*).xs.len()`)도 panic이라
    보수적이다.
  - 대안은 돌려준 borrow가 사는 동안 `_ref`를 늘리는 것이다. 숨은 지역 변수의 lifetime을 문장 뒤로 옮기는 일이라 미뤘다.
- Fable 리뷰 반영:
  - 바깥 참조 교체(`&h2.h.m.*`에서 `GH2.h = ...`, `&GH.m.*`에서 `GH = ...`): 가는 길의 참조를 모두 표시한다(`markArg`가
    `lastHopRef`를 되풀이).
  - 함수 값 호출은 callee가 없어 `scope` 인자를 몰랐다. 이제 `markCallArgs`가 시그니처의 `scope_param_idx`를 받는다.
  - 상수가 아닌 인덱스의 값 매개변수 · `&p` 꼴(`usew([2]W{..}[k])`, `uses(&[2]W{..}[k].p.xs)`)은 `tempSlot`이 실패하면
    `wrappedPlaces` · `lentTempSlot`이 리터럴 전체로 올라간다.
  - 변환한 옵션(`?&M(&m.*)`)은 builtin `@init` 호출과 옵션 리터럴 `{tag, payload}`를 따라간다.
  - 분기 값 수신자는 숨은 지역 변수가 분기 결과 지역 변수를 복사하므로 `rootLocal`이 그 복사를 따라간다.
  - `clearWrapped`는 고른 부분이 아니라 리터럴 전체(`tempRoot`)의 `later`를 지운다(`t += rdm(W3{p: &m.*, q: &m.*}.p)`
    오탐).
  - 참조 표시 문구는 참조 이름(`h.m`)을 쓴다.
- 남긴 것: 참조 표시는 공유 표시라, 그 참조를 든 객체를 callee가 exclusive하게 빌리면(`GC.*.touch()`) panic한다(기존
  exclusive 규칙과 같은 꼴, 문서화). 없애려면 위 대안(`_ref`의 lifetime 연장)이 필요하다.
- 테스트: `alias_lit_unwrap_panic`, `alias_lit_receiver_panic`, `alias_lit_lent_place_panic`, `alias_lit_index_panic`,
  `alias_lit_scope_span_panic`, `alias_lit_branch_field_error`, `alias_scope_ref_swap_panic`,
  `alias_scope_ref_swap_wrapped_panic`, `alias_lit_conv_option_panic`, `alias_lit_index_value_panic`,
  `alias_lit_branch_receiver_error`, `alias_scope_ref_outer_panic`, `alias_scope_ref_func_value_panic`, `alias_lit_ok`.

## `scope` 빌림의 마지막 꼴 (2026-12-13, findings N-16 남은 것)

사용자: "N-16 잔여". 앞 절들이 남긴 callee 쪽 세 꼴, trait 객체 수신자, `!else |e|:` 블록 결과 인자를 막았다.

- callee 지역 변수: `deepRef`가 지역 변수의 값 경로를 따라간다. `.field`(수신자가 포인터 · borrow가 아닌 값),
  `.unwrap_nz`, `.deref(.unwrap_addr(.address_of(x)))`(`o.?`)에서 바탕 지역 변수까지 내려가, 그 변수가 `AliasHold.deep`
  표시의 holder인지 본다(`isDeepLocal`). 막는 꼴은 `b := B{p: &hr.next.?.xs[0]}; return b.p`, `b.p = ...` 대입,
  `o := hr.next.?.opt(); return o.?`다.
- `for` 캡처: borrow 순회의 캡처는 hold를 만들지 않아(루프 표시가 맡음) holder가 아니다. 그래서 반복 대상이
  `deepIterable`(`scope` 매개변수 너머가 아닌 `^` 뒤 자리)이면 `for` 문이 캡처를 `Chunk.alias_deep_locals`에
  적는다(`noteDeepCapture`, 본문 클로저가 이름으로 찾음). 그 변수의 복사(`y := x`)는 `checkHoldOutlives`가 이어 적는다.
  블록이 끝나면 `dropHolds`가 뺀다.
- trait 객체: `call_trait`는 `scope` 정보도 대상 타입도 없어 표시할 수 없다. 그래서 borrow(`borrow_only`)를 돌려주는
  `call_trait`를 `scopeReceiver`가 `unheld`(`trait`)로 낸다. 표시가 필요한 곳(지역 변수가 담음, 실행 코드를 부를 수 있는
  호출의 인자)에서는 `reportUnheldRef`가 trait 문구로 오류를 낸다. 같은 식 안의 사용(`print(d.fst().*)`)은 그대로다.
  - 대안은 실행 시간에 객체 크기를 읽어 표시하는 것이다. VM 쪽 크기 조회가 필요해 미뤘다.
- `!else |e|:` 블록: `.unwrap_res_or_block`이 결과 식 앞의 `alias_created` 길이를 잡고 `semaUnwrapResElse` 뒤
  `noteBranchResult`를 부른다(`?else:` 블록과 같음). `for`의 `else |err|:`는 인자 자리가 아니라 뺐다.
- Fable 리뷰(2026-12-13) 반영:
  - trait 메서드의 `scope`가 수신자가 아닌 인자면(`d.sel(&s)`) 그 인자를 표시한다(`CallTrait.scope_idx`, trait 선언의
    암묵 수신자는 `cy.NullU8`).
  - `&d.fst().*`를 담는 것도 trait 오류다(`traitCallUnder`).
  - 문구를 "지역이나 대상을 바꿀 수 있는 호출이 담을 수 없다"로 바꿨다(`print(d.fst())`처럼 인자로 넘긴 경우도 맞게).
    분기 값 인자 문구에는 `!else`를 넣었다.
- 리뷰가 찾은 남은 구멍은 모두 이 변경 전부터 있던 것이다(findings N-42 · N-43). callee 쪽은 `deepRef`가 꼴별 대조라
  지역 변수를 거치는 흐름(분기 값, `?else` 기본값, borrow의 borrow, `?&T(x)` 변환, 다중 대입, 벡터 원소)을 다 따라가지
  못한다.
  - 근본 해법 후보는 borrow 검사기의 loan · owner 전파(`borrow_loans`, `borrow_pending`, `borrow_via`)에 "다른 `^`를
    지남" 비트를 얹어 `checkReturnOwners`가 보는 것이다. borrow 검사기가 이미 모든 흐름을 따라가므로 꼴을 하나씩 더할
    필요가 없다. 사용자 결정 대기.
- 남은 꼴(오탐, 안전 쪽): `ident(if (c) &h.xs[0] else first_of(&h))`, 조건 안 분기 값의 `alias_branch_srcs` 과포함.
  재대입한 깊은 지역 변수(`y = &hr.xs[0]; return y`)는 2026-12-13 N-42에서 고쳤다.
- 테스트: `scope_return_deep_field_error`, `scope_return_deep_option_error`, `scope_return_deep_for_error`,
  `alias_trait_scope_error`, `alias_res_else_later_arg_error`, `scope_return_ref`에 되는 꼴.

## 호출 결과 span의 원소와 옵션 변환 (2026-12-13, findings N-43 일부)

- 원인: `&hh.items()[0]`는 `@index_addr(&_temp, 0).*`가 된다. span을 주소로 넘기려고
  `sema_move.semaEnsureAddressable`(관리 값이면 `semaManage`)이 호출 결과를 식이 끝날 때까지 사는 `_temp`에 담는다. 문장
  끝에서 `collectPlaces`가 돌 때는 그 지역 변수가 이미 스택에 없어 원래 호출을 볼 수 없었다.
- 고침: 두 함수가 `scope` 호출(`borrow_only` 결과의 `.call` · `.call_trait`)을 담을 때 (`_temp`를 읽는 IR 식, 호출)을
  `Chunk.alias_temp_src`에 적는다. 이 기록은 `StmtMark` · `resetStmt`가 문장 단위로 비우고, 겹쳐 싣기 후보를 버릴 때도
  비운다. IR 식은 포인터 동일성으로 찾는다. `collectPlaces`의 `.address_of`는 자리를 따라 내려가다 그런 지역 변수를
  만나면(`tempCallUnder`) 그 호출의 자리를 모은다. 그 결과 구체 타입은 수신자 `hh`를 모으고, trait 객체는 기존 trait
  컴파일 오류를 낸다.
- `?&str(x)`는 `Option.@init(scope x Self)` 호출이고 인자는 옵션 `.init` 리터럴이다. `collectPlaces`는 builtin `@init`의
  옵션 리터럴 인자를 통째로 본다. `&span[i]`와 구조체 리터럴 안의 borrow도 여기에 든다. `scopeReceiver`는 `.lift` ·
  `.init_case`를 벗기고 옵션 `.init`의 인자를 본다(호출 인자 · `sourceLocal` 경로).
- 리뷰(Fable)가 찾은 남은 꼴이다. 모두 이번 변경 전부터 있었다.
  - trait span `for`.
  - 분기 값 안의 `&hh.items()[0]`. 분기의 문장이 끝나며 `alias_temp_src`가 비워지는 것으로 추정한다.
  - `scope &T` 결과의 자리(`&hh.fst().*`, 구체 타입).
  - span 원소에서 다시 부른 `scope` 호출(`hh.elems()[0].tags.span()`). `scopeReceiver`가 `_temp`를 보지 않는다.
  - 값 타입 전역 변수(`&G.items()[0]`).
- 같은 `_temp`를 거치면 컴파일 타임 borrow 검사도 통과한다(findings N-45, `^T` 없이 `r := &xs.span()[0]; xs = {...}`).
- 새로 거절: 인덱스에 호출이 있는 원소 borrow(`&hh.items()[hh.items().len() - 1]`)와 다중 선언은 기존 "later call"
  규칙에 걸린다.
- 기존 오탐(이번과 무관, 다음 절에서 고침): `while hh.items().len() < 4: h2.xs = ...`는 조건의 `scope` 호출 표시가 본문
  동안 남아 panic한다.
- 테스트: `alias_scope_span_elem(_panic)`, `alias_scope_option_conv_panic`, `alias_scope_option_elem_panic`,
  `alias_scope_option_struct_panic`, `alias_trait_span_elem_error`, `alias_trait_option_conv_error`.

## `scope` 호출을 거친 빌림의 남은 꼴과 조건 오탐 (2026-12-13, findings N-43 세션 1)

- 분기 값: `if (c) &hh.items()[0] else ...`의 `&_temp[0]`은 `findAnchor`가 `_temp` 지역 변수에서 멈춰 `noteBorrowExpr`가
  기록하지 않았다. 분기 결과가 담긴 숨은 지역 변수를 다시 지역 변수에 담으면 `keptPlaces`는 `alias_created`에서만 자리를
  찾는다. 이제 자리가 참조 뒤를 빌리는 `scope` 호출을 지나면 기록한다(`callBehindRef`). 전역 변수 `G`는 앵커가
  아니므로(`findAnchor`) 세지 않는다. 처음 판은 `refAnchored`로 전역 변수도 세어 `show(if (c) &G.items()[0] else ...)`를
  거절했다(Fable 리뷰).
- 경로 안의 구체 `scope` 호출(`&hh.fst().*`, `&hh.efst().name`): `tempCallUnder`가 `alias_temp_src`의 `_temp`뿐 아니라
  경로의 `.call`도 본다. builtin `@index_addr`를 만나면 컨테이너로 내려가고, `scope` 매개변수가 있고 결과가
  `borrow_only`인 호출을 만나면 그 호출을 돌려준다. `collectPlaces`는 `scope` 호출의 수신자 자리 아래에 있는 호출도
  되짚는다(`hh.elems()[0].tags.span()`).
- 값 타입 전역 변수: `borrowsIntoGlobalBuffer`가 `_temp`(`sema_alias.tempCallOf`), `Span.@index_addr`(`isSpanIndex`),
  옵션 변환(`isOptionInit`), `.lift` · `.init_case` · 옵션 · 구조체 리터럴을 따라간다. 한계(64걸음 · 깊이 8)를 넘으면
  빌린 것으로 본다.
- 전역 리스트를 빌린 분기 값(`r := if (c) &G.xs[0] else &d`, `o ?else &G.xs[0]`): 이번 변경 전부터 있던 구멍이다.
  `noteBranchValue`가 `Chunk.alias_global_branch`에 (노드, `alias_created` 길이)를 적는다. 그 분기 식의
  `noteBranchResult`는 자기 분기의 항목을 거둬, 결과를 담는 숨은 지역 변수의 선언을 `global_take_res`에 올린다. 그래서
  감싼 꼴(`?&str(if ...)`, `&(if ...).*`, `W{p: if ...}`)도 같은 규칙에 걸리고, 조건 안에서만 쓰인 안쪽 `if`는 바깥
  결과로 새지 않는다. 첫 판은 문장 단위 플래그라 `r := if ((if (c) &G.xs[1] else &G.xs[0]).len() > 3) &a else &b`를
  거절했다(Fable 리뷰). `borrowsIntoGlobalBuffer`의 `.local` 분기는 죽은 지역 변수도 IR id로 찾는다(`declOfIrLocal`,
  이미 읽힌 분기 결과 지역 변수는 `.dead`이다).
- 조건 오탐: borrow를 돌려주는 호출의 표시는 문장 끝까지 남는데(`endCallMarks`), `if` · `while`(`else if` 포함)의 문장
  끝은 본문 뒤다. 이제 `sema_stmt.semaCondExpr`가 조건 값을 숨은 `_cond` 지역 변수에 담고, 조건이 만든 숨은 지역 변수를
  바로 소멸시키고 그 borrow를 해제한다. 부수 효과로 조건 임시 값의 `@deinit`이 본문 전에 돈다. unwrap 캡처
  조건(`if e |v|`)은 그대로다.
- 이번 변경 전부터 있던 구멍 가운데 리뷰가 찾은 것: unwrap 캡처와 호출 인자의 분기 값이 전역 변수를 빌리는 것(N-47),
  분기 값 span의 원소와 `for`(N-48).
- 그대로 둔 오탐은 둘이다.
  - `show(if (true) G.fst() else G.fst())`가 'An argument borrows `G` behind a reference ...'로
    거절된다(`noteScopeValue`의 `refAnchored`).
  - 마지막 사용 판정이 문자열 글자 안의 이름을 센다. N-44의 남은 꼴이고, `&hh.fst().*`도 이제 표시되면서 드러났다.
- 테스트: `alias_scope_{branch_elem,else_elem,switch_elem,call_deref,call_field,elem_span}_panic`,
  `alias_scope_branch_cond`,
  `global_{scope_span_elem,scope_option_conv,branch_buffer,else_buffer,struct_lit_buffer}_error`.

## 전역 리스트를 빌린 캡처 · 인자와 갈래 값 span (2026-12-13, findings N-47 · N-48, 마감 계획 세션 2)

- unwrap 캡처: `sema_stmt.semaCaptureUnwrap`이 페이로드가 `borrow_only`인 옵션을 `borrowsIntoGlobalBuffer`로 보고, 지역
  변수에 묶을 때와 같은 오류를 낸다. 사본 페이로드(`if G.m.get(k) |v|`)와 `for`의 원소 캡처(`elem_of`)는 보지 않는다.
- 호출 인자: 분기가 아닌 `take(&G.xs[0])`은 `markCallArgs`가 `G.xs`를 표시한다. 그러나 숨은 지역 변수에서 읽는 값(분기
  결과, 전역 변수를 잡은 호출의 `_res`)에는 표시할 자리가 없다. 그래서 `sema_borrow.borrowsIntoGlobalBufferByLocal`이
  참이면 스크립트를 돌리는 호출의 인자는 컴파일 오류다. 이 함수는 전역 변수 자체에서 출발한 경로는 빼고
  `global_take_res` 지역 변수로 끝나는 경로만 본다.
  - 세션 1이 받아들였던 `show(if (c) &G.items()[0] else ...)`도 같은 구멍이라 거절한다. `show`가 `G.xs = {}`를 하면
    해제된 메모리를 읽는다.
  - 리뷰 중 드러난 `take(G.get_or_put(k, v))`(callee가 `M = {}`)도 같은 규칙으로 닫았다.
- 분기 값 span의 원소: `keptPlaces`가 앵커 없는 자리(분기 결과를 담은 숨은 지역 변수의 `[0]`)를 먼저 버리고, 남은 것이
  없으면 문장의 분기 항목(`alias_created`)으로 되돌아간다. 전에는 버리기 전에 판정해서 되돌아가지 않았다.
- 분기 값 span의 순회: `sema_alias.markLoopBranches`가 `for` 머리에서 iterable 앞의 `alias_created` 항목(분기가 빌린
  자리)을 모아 루프 동안 표시한다. 전역 변수는 앵커가 아니므로(`findAnchor`) 필드 경로의 전역 변수(`fieldsOfGlobal`)를
  표시해, 분기가 아닌 `for G.items()`(`markLoop`)와 같은 panic을 낸다.
- 테스트: `global_capture_buffer_error`, `global_capture_branch_buffer_error`, `global_branch_arg_buffer_error`,
  `global_take_res_arg_error`, `alias_branch_span_elem_panic`, `alias_branch_span_loop_panic`,
  `alias_global_branch_loop_panic`.
- 리뷰(Fable)가 찾은 같은 계열의 남은 꼴과 고침:
  - N-49 루프: `markLoopBranches`는 iterable이 분기 결과 지역 변수 자체일 때만 봤다. 이제 `readsBranchResult`가 필드 ·
    deref · unwrap · 리터럴 · 호출 수신자(`[0..]`, `.span()`, `.?`, `[0].tags`)와 `_temp` 사본을 따라가 분기 결과 지역
    변수를 찾는다. 전역 자리는 필드 경로만 보던 것을 원소까지(`globalOfPlace`) 넓혀, 뿌리 전역 변수 전체를 표시한다.
    `for` 머리에는 전역 버퍼 규칙(`sema_borrow.globalBufferRoot`)을 두었다. 경로가 전역 변수에서
    출발하면(`for M['a'].span()`) 뿌리 전역 변수를 표시한다. 숨은 지역 변수를 거치면(`for M.get_or_put(k, {})`) 분기
    iterable이 아닌 한 컴파일 오류다.
  - N-50 분기 결과의 사본과 전역 자리: 분기 결과를 다시 담은 `_temp`를 `noteTempSrc`가 기록하고(`alias_temp_src`의
    `orig`가 `.local`), `tempCallUnder` · `borrowsIntoGlobalBuffer`가 따라간다. 전역 자리 자체를 빌린 분기
    결과(`if (c) &G.xs else ...`)는 `GlobalBranch.place`로 적어 `Chunk.global_place_res`에 올린다. 그 너머로 호출(원소 ·
    `span`)을 거치면 전역 버퍼의 borrow로 본다.
  - N-51 지역 변수에 담은 전역 변수의 borrow: `keptPlaces` · `holdPlace`의 앵커를 `keptAnchor`로 바꿨다. 이제 메모리를
    관리하는 전역 자리 자체(`gg := &G`, `xs := &G.xs`)도 지역 변수가 사는 동안 표시한다. 전역 자리의 borrow는 그
    자체로는 해제된 메모리를 가리키지 않지만, 그 지역 변수를 거친 원소 borrow는 버퍼를 가리킨다. 전역 변수를 대입할
    때만이 아니라 같은 전역 변수의 필드를 대입할 때도 지역 변수가 살아 있으면 panic한다(안전 쪽, 마지막 사용 뒤에는
    된다).
  - 남은 꼴: `take(&(if (c) ?[&]str(G.xs.span()) else none).?[0])`(옵션 분기의 `.?`, 세션 3의 N-53에서 고침), 구조체
    리터럴 분기의 필드가 iterable인 `for (if (c) Wp{s: hh.items()} else ...).s`(`f15`).
  - 오탐(안전 쪽): 분기 안에서 길이만 읽은 안쪽 분기도 표시한다(`m05` · `m06`).
    `w := W{p: &loc[(if ...).len()]}`(`h14`)와 `get_or_put` 결과에 프로그램 메서드를 부르는 것(`d04`)도 오탐이다.
- 테스트(리뷰 반영): `global_branch_span_elem_error`, `global_branch_place_arg_error`, `global_take_res_loop_error`,
  `alias_branch_span_path_loop_panic`, `alias_global_map_span_loop_panic`, `alias_global_local_borrow_panic`.
- 재리뷰(Fable)와 자동 보안 리뷰 반영:
  - `globalBufferRoot`의 `root`는 참을 돌려주는 경로에서만 적는다. 전에는 `.init`의 앞 인자가 거짓이어도 `G`를 남겨,
    `W2{a: &G.xs, s: M.get_or_put(...).span()}.s`에서 `M`을 표시하지 않았다.
  - 분기 iterable의 한 분기가 숨은 지역 변수(`get_or_put` 결과, 그런 안쪽 분기)로 전역 버퍼를 빌리면 표시할 수 없어
    오류를 낸다(`GlobalBranch.unmarked` → `Chunk.global_unmarked_res`, `borrowsIntoUnmarkedBranch`). 이름으로 빌린 안쪽
    분기는 표시를 물려받는다.
  - 오탐: `for` 머리가 뿌리 전역 변수 전체를 표시해 `for S.rows[i] |x|: S.seen.append(x)`가 panic했다. 이제 `scope`
    호출의 수신자 자리(`markLoopGlobalCall`, `M['a']` · `S.rows[0]`)를 표시하고, 호출 없는 경로는 `markLoop`에 맡긴다.
  - 오탐: N-51을 고친 뒤로 마지막 사용 판정(`lastNamingStmt`)의 텍스트 일치가 실행 시간 panic을 좌우하게 됐다. 그래서
    주석과 문자열의 글자 부분을 빼고 센다(`codeText`).
  - `keptAnchor`가 `[N]T` 전역 변수의 원소(`gg := &GV[0]`)도 받고 벡터를 앵커로 한다.
  - 남은 것(둘 다 아래 세션 3에서 고침): 리스트 원소를 통째로 대입할 때의 쓰기 검사(N-52), 전역 자리의 borrow가 분기 ·
    다중 선언 · 클로저 · out 매개변수로 흐르는 것(N-53).
  - 오탐(안전 쪽): 읽기만 하는 `cfg := &Config`가 살아 있는 동안 `Config`의 필드를 바꾸면 panic한다.
- 세션 3(N-52): 리스트 원소를 통째로 대입하면 `@set_index` 호출로 낮춰져 쓰기 검사(`checkWrite`)를 거치지 않았다. 이제
  옛 원소가 메모리를 관리하면 수신자 자리(`G.es`)로 `checkWrite`를 부른다. `@index_addr` 원소
  자리(`G.es[0].tags = {}`)의 앵커도 컨테이너라 표시가 같다. 시험 `alias_global_elem_set_panic`,
  `alias_global_elem_set_loop_panic`.
- 세션 3(N-53): 전역 자리 자체의 borrow(`&G`, `&G.xs`)는 참조 뒤 자리가 아니라 `alias_created`에 오르지 않는다. 오르게
  하면 `checkBranchArg` · `checkNoLaterCall` 등이 함께 반응한다. 그래서 따로 `Chunk.alias_global_created`에 적고 두 곳만
  읽는다. 하나는 `keptPlaces`의 되돌아가기(지역 변수에 묶은 분기 값 · `?else` · `_multi`)이고, 다른 하나는
  `markLoopBranches`(분기 값 순회)이다. 분기 순회를 알아보는 `readsBranchResult`는 `global_place_res`의 숨은 지역 변수도
  본다.
  - 인자 쪽: `borrowsGlobalPlace`가 안쪽 분기의 숨은 지역 변수를 따라가고(중첩 분기), `borrowsIntoGlobalBuffer2`가 옵션
    분기의 `.?`(`.unwrap_addr`)를 지난다. 둘 다 N-50과 같은 컴파일 오류가 된다.
  - out 매개변수: `addFieldBorrowLoan`이 주인 없는 borrow(`&G`)를 만나면 일찍 돌아가 표시가 없었다. 이제 받는 지역
    변수에 `keepLocalBorrow`를 건다(주인 `NullId`, 지역 변수가 살아 있는 동안).
  - 클로저: 표시는 지역 변수의 마지막 사용(`lastNamingStmt`)에서 끝나는데 lambda는 그 뒤에 돌 수 있다. 그래서 표시를
    지닌 지역 변수(`holdsMark`)의 캡처는 컴파일 오류다. 참조 뒤 자리를 빌린 지역 변수(`xs := &h.xs`)도 같다. 표시를
    lambda의 lifetime까지 늘리는 안은 lambda 값이 복사되고 옮겨지는 흐름을 따라야 해서 하지 않았다.
  - 시험 `alias_global_branch_local_panic`, `alias_global_place_branch_loop_panic`, `alias_global_multi_decl_panic`,
    `alias_global_out_param_panic`, `global_branch_option_arg_error`, `lambda_capture_global_borrow_error`.
- N-52 리뷰(Fable): 참조 수신자(`p[0] = v`, `p ^[]E`)는 컨테이너 자리가 아니고, 캡처된 수신자는 주소가 없어 'TODO:
  captured' 컴파일 오류가 났다(회귀). 둘은 `checkWrite`를 건너뛴다(`alias_ref_list_elem_set`).
  - 같은 리뷰가 찾은 참조 리스트의 원소 앵커(N-54), span 원소를 통째로 대입하는 것(N-55), 버퍼를 나눠 가진 `[]T`
    사본(N-56)은 등록부에 남겼다.
  - 오탐: 전역 리스트를 값으로 순회하는 중에 원소를 교체하면 panic한다. 지역 리스트는 전부터 컴파일 오류라, 규칙을 맞춘
    것으로 보고 문서화했다.
- 세션 3(N-54): 자동으로 역참조한 참조 수신자(`p[0]` of `p ^[]E`)에서는 `@index_addr`의 첫 인자가 `address_of`가 아니라
  참조 그 자체라 앵커가 없었다. 이제 `anchorOf`가 참조를 `holdPointer`로 잡고, 그 대상 `deref`를 새로 만들어 앵커로
  한다(`p.*[0]`과 같은 범위). 순수 함수인 `findAnchor`는 IR을 만들 수 없어 참조 자체를 돌려주고, 표시하는 두
  곳(`holdPlace`, `markLoopBranches`)이 사본을 `refTarget`으로 감싼다. 시험 `alias_ref_list_elem_panic`,
  `alias_ref_list_local_panic`.
- 세션 3(N-55): span 매개변수의 원소를 통째로 대입하는 것은 이미 컴파일 오류였다(`span_assign_managed_error`). 호출이
  돌려준 span(`G.es.span()[0]`, `scope` 메서드의 `[&]E`)은 `placeThroughShared`의 호출 분기가 `@index_addr`만 봐서
  빠졌다. 이제 바깥쪽(`inside`)에서 만난 span 타입 호출 결과를 `.span`으로 본다. 시험 `span_call_assign_managed_error`.
- N-53 리뷰(Fable) 반영:
  - 오탐(회귀): 문장의 모든 `&G`를 줍던 탓에, 조건이나 인자로만 쓴 `&G`(`if (cnt(&G) > 0) &d else &d2`)가 지역 변수를
    전역 표시로 묶었다. `created` 비교가 `alias_created` 길이를 써서, 머리의 `&G`가 본문 문장으로 새기도 했다. 이제
    `noteBranchValue`가 전역 자리를 빌린 분기 값만 적고, 시작점은 `alias_global_created` 자신의
    길이(`StmtMark.global_created`, `Chunk.alias_stmt_global_created`)로 거른다. 다중 선언은 `holdPending`이 살아 있는
    숨은 지역 변수(`_multi`)의 값도 되짚어 닫는다.
  - 구멍: 값에 다른 자리가 보이면(`W2{a: &K, b: if ...}`) 되돌아가기를 건너뛰었다. 이제 값이 문장과 함께 끝난 지역 변수를
    읽으면(`readsGoneLocal`) 되돌아간다. 참조 쪽(`W2{a: &h.*, b: if (c) &k.* else &k.*}`)도 같이 닫힌다.
  - 구멍: callee가 `&&` 매개변수에 `&G`를 쓰면(`out.p = &G`) 호출자가 표시할 근거가 없다. 그래서 `return &G`처럼 callee
    쪽에서 컴파일 오류를 낸다. 지역 borrow(`o := &&w; o.p = &G`)는 그 borrow가 가리키는 지역 변수(`borrow_via` ·
    `parent_local`)가 표시를 지닌다.
  - 동작 변화: `for (if (c) &G else &G).items() |x|`가 컴파일 오류에서 실행 시간 표시로 바뀌었다(`readsBranchResult`가
    `global_place_res`를 봄). 본문의 변경은 panic으로 잡혀 건전하다.
  - 남은 오탐: 다시 묶어 표시가 끝난 지역 변수(`var gg &H = &G; ...; gg = &d`)도 lambda 캡처가 거부된다(`holdsMark`가
    항목만 봄).
  - 시험 `alias_global_cond_borrow`, `alias_global_literal_branch_panic`, `global_out_param_store_error`.
- 세션 3 리뷰(Fable, N-54 · N-55 · `prev`) 반영:
  - 회귀: `findAnchor`는 참조 수신자에 참조 자체를 돌려주고, 표시 쪽은 `^T` 타입이면 무조건 `deref`로 감쌌다. 그래서
    원래 앵커였던 `^T` 필드 슬롯(`r := &a.n.r`)의 표시가 대상 리스트로 옮겨 갔다(슬롯을 든 객체가 해제돼
    use-after-free). 이제 `findAnchor`는 인덱스 호출(`@index_addr(p, 0)`)을 돌려주고, `cloneAnchor`가 그 경우에만
    `p.*`를 만든다(`alias_ref_field_slot_borrow`).
  - 구멍: 한 대입이 주인 둘을 주면(`prev = if (c) x else &d[0]`) 첫 주인만 봐서 완화가 둘째를 가렸다. 이제 얻은 주인마다
    검사한다(`checkLoopOwner`, `borrow_loop_prev_two_owners_error`). 주인이 참조 · 포인터면 완화하지 않는다.
    `for p.* |&x|`에서는 루프 표시가 끝난 뒤 다른 참조로 바뀔 수 있기 때문이다. 같은 뿌리의 기존 구멍 N-57은
    2026-12-22에 닫았다(아래 '루프 캡처를 루프 뒤까지 담기' 절).
  - 구멍: callee가 매개변수의 대상을 지역 변수로 다시 빌려 `&G`를 쓰면(`o := &&out.*; o.p = &G`) 통과했다. 이제 borrow
    지역 변수를 따라 올라가, 출처가 함수 밖이거나 매개변수면 같은 컴파일 오류를 낸다(`global_out_param_reborrow_error`).
  - 남은 것은 다음과 같다.
    - `getRef()[0] = E{...}`(N-54 행).
    - 루프 캡처를 루프 뒤까지 담는 것(N-57).
    - 다중 대입으로 다시 묶을 때의 컴파일러 panic(N-58). 2026-12-13에 고쳤다. `borrowOwner`가 주인 없는 `_multi`를
      주인으로 치지 않는다.
    - 조건 인자의 안쪽 분기에서 나는 오탐(`cnt(if (c) &G else &K)`).
    - 블록 안 `o := &&w; o.p = &G`의 오류 문구가 '... past this block'으로 나오는 것.
- (2026-12-22 대부분 고침, '버퍼를 나눠 가진 슬라이스의 실행 시간 표시' 절) N-56(`[]T` 사본의 버퍼 공유)은 고치지
  않았다. 사본이 버퍼를 나누는 것은 결정(`project_slice_append_aliasing.md` 결정 4)이고, 이름 단위 검사로는 닿지 않는다.
  고친다면 원소를 쓸 때 사본을 만들거나(쓰기 시 복사) 버퍼 단위로 표시해야 해서, 1.0 전 설계 항목으로 둔다.

## 마감 판정 (2026-12-13, 마감 계획 세션 3)

borrow 마감 계획(세 세션)의 끝에서 남은 항목을 이렇게 정했다. 열린 구멍과 안전 쪽 오탐은 등록부 N-행과 `docs.md`에
한계로 둔다.

- 안전 쪽 오탐은 고치지 않는다. 모두 컴파일 오류나 panic으로 거절하는 쪽이라 건전성은 지킨다. 고치려면 분기별 흐름을 더
  정밀하게 따라야 해서 꼴 대조가 늘어난다(N-42 때 멈춘 이유와 같다).
  - `ident(if (c) &h.xs[0] else first_of(&h))`, 조건 안의 분기 값까지 지나치게 포함하는 것.
  - 읽기만 하는 `cfg := &Config`가 사는 동안 `Config`의 필드를 바꾸면 나는 panic. N-51의 표시는 읽기와 쓰기를 가리지
    않는다.
  - 분기 안에서 길이만 읽은 안쪽 분기의 표시, `get_or_put` 결과에 프로그램 메서드를 부르면 나는 오류.
  - 다시 묶어 표시가 끝난 지역 변수의 lambda 캡처 거부(N-53 리뷰 D), 전역 리스트를 값으로 순회하는 중에 원소를 교체하면
    나는 panic(N-52 리뷰 R2).
- `deepRef`의 꼴별 분기는 남긴다. 식 자체의 경로(`return &hr.next.?.xs[0]`)를 보는 데 쓰이고, 지역 변수를 거치는 흐름은
  borrow 검사기의 깊은 비트 전파(N-42 결정)가 맡는다. 새 꼴을 더하지 않는다.
- (2026-12-23에 뒤집음, 아래 'trait 객체 span의 순회' 절) N-43의 trait span 순회(`for d.items() |x|`)는 한계로 둔다.
  표시하려면 `heap.Trait.impl` 객체 주소와 헤더 type id로 크기를 찾는 VM 쪽 조회가 필요하다. 컴파일 오류로 막으면 흔한
  유효 코드를 거부한다. `docs.md` trait 절에 적었다.
- (2026-12-22에 뒤집음, 실행 시간 표시로 대부분 막음) N-56(`[]T` 사본의 버퍼 공유)은 1.0 전 설계 항목으로 둔다(위 세션 3
  절).
- 대입 뒤 `break`, 앞 원소 기억(`prev`)은 완화했다(`project_borrow_model.md` N-46 절).

## span 원소 빌림의 주인 (2026-12-13, findings N-45)

- borrow 검사기는 주인을 `ExprResult.parent_local`로 잇는다. `Span.@index_addr`(`ConstSpan`도)는 raw `Ptr[T]`를 돌려줘
  주인이 없었다. 그래서 `&sp[0]`은 주인 없는 `&T`가 되고 `bindBorrowLocal`이 아무것도 세지 않았다. `^T`와 무관하게 값
  지역 변수만으로도 뚫렸다(`sp := xs.span(); r := &sp[0]; xs = {...}`, `&xs.span()[0]`, `&h.items()[0]`).
- 고침: `sema_access.semaIndexExpr`가 span 수신자의 `@index_addr` 포인터 결과에 수신자의 `parent_local`을 단다. `r`의
  주인은 `borrowOwnerOf(sp)` = `xs`가 되고, `sp`의 borrow가 끝나도 `r`의 borrow가 `xs`에 남는다. N-43 리뷰가 처음 세운
  `_temp` 가설(`semaEnsureAddressable`의 숨은 지역 변수에 `bindBorrowLocal`)은 틀렸다.
- borrow를 담은 span 지역 변수는 건너뛰고 그 `parent_local`로 올라간다. span 매개변수처럼 주인이 없으면 그 지역 변수를
  주인으로 한다. 원소는 span 지역 변수가 아니라 span이 빌린 메모리에 있기 때문이다. 첫 판은 span 지역 변수를 주인으로
  두어, 안쪽 블록의 `row := rows[i].span()`에서 `best = &row[j]`가 '`best` can not outlive `row`.'로 거절됐다(Fable
  리뷰).
- 리뷰: 남은 구멍 · crash · 누수는 없었다. 함께 닫힌 꼴은 `&sp[1..][0]`, `B{r: &sp[0]}`, `if` 식 분기,
  `for vv |s|: keep = &s[0]`, `if o |s|:` 캡처다. `fn fill(out &&B, scope s [&]str): out.r = &s[0]`은 그대로
  거절한다('The value behind `out` cannot outlive `s`.', `out.sp = s`와 같은 기존 규칙). `[&const]T`는 `@index_addr`가
  없어 `&cs[0]`부터 거절된다.
- 테스트: `borrow_span_elem_error`, `borrow_span_call_elem_error`, `borrow_span_elem`.

## 깊은 빌림을 빌림 검사기가 전파 (2026-12-13, findings N-42)

- 사용자 결정: 꼴별 대조(`deepRef`에 IR 꼴을 하나씩 더함)를 멈추고 borrow 검사기의 전파에 비트를 얹는다.
- 비트는 둘이다. `Local.borrow_deep`은 지역 변수의 borrow가 `scope` 매개변수가 아닌 `^`를 지났다는 표시다.
  `BorrowOwner.deep`은 문장이 짓는 값의 부분이 그런 borrow라는 표시이고, 메시지용 IR 식을 담는다. 판정은
  `sema_alias.valueDeep`이 한다. `deepRef`(식 자체의 경로)나, 값을 읽어 온 지역 변수(`recParentLocal`)의 비트를 본다.
  `deepRef`의 `.local` 분기도 비트를 본다.
- 전파는 다음 함수가 맡는다.
  - `bindBorrowLocal`: 값과 문장의 분기 부분으로 비트를 다시 계산한다. 재대입이면 새 값으로 계산한다.
  - `addFieldBorrowLoan`: 필드 대입은 비트를 더하기만 한다.
  - `noteBorrowValue` · `noteBorrowLocal`: 분기 · 리터럴 · 클로저 부분에 `deep` 항목을 적는다.
  - `declareHiddenLocal`: `_opt` 같은 숨은 지역 변수가 초기값의 비트를 받는다. `if` · `while` 캡처는 그 지역 변수에서
    읽는다.
  - `unbindBorrowLocal`: 비트를 지운다.
  - `noteDeepCapture`: 루프 캡처의 비트를 켠다.
- 합류: `sema_assign`의 지역 변수 재대입은, 지역 변수가 현재 블록 밖에서 선언됐으면 전의 비트를 유지한다(owner의 `kept`
  규칙과 같음, `if c: y = p`).
- 루프: 단일 패스라 back-edge(`q = p; p = x`가 다음 반복에 `q`로 옮김)를 못 본다. 루프 안에서 바깥 지역 변수의 비트는
  늘기만 한다(합류 규칙). 그래서 루프 앞의 지역 변수가 루프 안에서 처음 깊어지면 오류로 한다(`checkLoopDeep`, 재대입 ·
  필드 대입). 루프 안의 지역 변수는 반복마다 새로 선언돼 해당하지 않는다. 같은 back-edge 구멍이 owner 검사에도
  있다(findings N-46, 이번 변경 전부터).
- 검사: `checkReturnOwners` 끝의 `checkReturnHops`가 `valueDeep(expr)`, 문장의 `pendingDeep`, `deepCreated` 순으로 본다.
- 걷어낸 것: `Chunk.alias_deep_locals`(루프 캡처 목록과 `checkHoldOutlives`의 복사 이어 적기), `AliasHold.deep`(hold로
  깊은 지역 변수를 찾던 것). 둘 다 재대입해도 남아 오탐을 냈다.
- 비용: `Local`이 한 워드 늘었다(64비트 80 → 88, 32비트 60 → 64, runtime safety 기준). `valueDeep`은 `scope` 함수의
  `borrow_only` 값에서만 일한다.
- 테스트:
  `scope_return_deep_{borrow_of_borrow,struct_borrow,if_value,else_local,result_else,option_conv,vector, multi_assign,switch_capture,while_capture,branch_join,loop}_error`,
  `scope_return_deep_reassign`.
- Fable 리뷰(2026-12-13): 분기 안의 재대입이 비트를 지우는 것(5꼴)과 루프 back-edge(2꼴)를 찾아 위 두 규칙으로 막았다.
  프레임 지역 변수의 같은 back-edge는 N-46에 있다. `borrow_pending`의 `owner = NullId` 항목은 모든 독자가 건너뛰는 것을
  확인했다. 오탐은 찾지 못했다.


## 버퍼를 나눠 가진 슬라이스의 실행 시간 표시 (2026-12-22, findings N-61, N-56)

`[]T`의 사본 · 범위 · 인자는 원소 버퍼를 나눠 갖는데(`project_slice_append_aliasing.md` 결정 4), borrow 검사기는 이름
단위로 셌다. 그래서 `t := &xs[0][0]; v := xs[0..1]; v[0] = {...}; print(t.*)`가 통과하고 해제된 메모리를 읽었다.

### 버린 안: 정적 묶음 (커밋 500a6faf, 되돌림)

같은 함수의 slice 지역 변수를 사본 · 범위 관계로 묶어(`Local.buf_group`) 원소 쓰기와 `&&`를 함께 검사했다. Fable 리뷰가
같은 함수 안에서도 통과하는 꼴 여섯을 재현했다.

- `move`로 옮긴 값. 오류 문구가 권한 수정이 검사를 껐다.
- 따라가지 못한 오른쪽 값이 묶음을 지우는 것.
- `if` · `switch` 식 · 다중 선언 · 옵션 캡처.
- 메서드 안 `w := self.xs`.
- `r.* = xs`.
- 원소 사본 `row := rows[0]`.

루프는 단일 패스라 읽기와 쓰기를 가리지 못해, 창(window) 패턴 같은 정상 코드가 오류였다. 함수 인자 · 구조체 · 반환값에는
처음부터 닿지 못했다. 사용자 결정(2026-12-22): 실행 시간 주소 표시로 간다.

### 결정

- 단위는 slice가 보는 원소 전체다: `xs.ptr`부터 `xs._len * size(T)`까지. 인덱스 없이 다시 읽을 수 있어 문장이 끝난 뒤
  표시할 수 있고, borrow 검사기의 단위(이름 전체)와 같다. 원소가 관리형인 slice만 다룬다(관리형이 아니면 제자리 쓰기).
- 표시(`sema_alias.holdSliceBuffers`): 문장이 원소 borrow를 지역 변수에 담으면(`keepLocalBorrow`가 모은 것) 빌린
  자리에서 뿌리까지 지나는 관리형 slice마다 `_mark` 지역 변수를 둔다(`t := &zs[0][0][0]`은 `zs`와 `zs[0]`).
  - 경로는 필드 · `.*` · `.?`와, 인덱스가 상수나 지역 변수인 `@index_addr`만 다시 읽는다(`slicePath`, `cloneSlicePath`).
    다른 인덱스(`xs[f()]`) 아래의 slice는 건너뛴다.
  - `if` 식처럼 숨은 지역 변수에서 읽은 값은 그 문장이 쓴 원소 borrow(`Chunk.alias_slice_created`)로 찾는다.
  - 표시의 끝은 기존 `AliasHold`와 같다. 주인을 빌린 지역 변수가 없어지면 끝나고, 아니면 블록 끝에서 끝난다.
- 루프: `for xs |&x|`는 루프 동안 공유 표시 하나를 둔다(`markLoopSlice`). `for xs |&&x|`는 파서가 `x := &&xs[i]`로
  푸는데, 반복마다 표시하면 ReleaseFast에서 2.8배 느려진다. 그래서 루프 앞에 독점 표시 하나를 두고(`markExLoopSlice`)
  루프 안의 같은 경로 표시는 건너뛴다(`Chunk.alias_loop_slices`). 복사 캡처(`for xs |x|`)는 표시하지 않았다(캡처가
  사본이라 안전). 2026-12-26부터는 표시한다('지역 목록의 루프 · 인자 기록' 절).
- 검사: 원소 쓰기는 그 원소를 담은 slice(잎에 가장 가까운 것)가 보는 범위로 `@borrow_check`를 한다. `@set_index` 경로는
  수신자 slice로 검사하고(`checkSliceWrite`), `@index_addr` · 필드 · `p.*` 쓰기는 `checkWrite` 안에서
  검사한다(`checkSliceElemWrite`).
- 원소를 `&&` 인자 · 수신자로 스크립트 함수에 넘기면(`ys[0].reset()`) 표시 대신 검사 하나를 한다. 표시(push/pop)는 원소
  수신자 호출(`xs[i].get()`)을 3배 느리게 해서 버렸다. 그래서 `&` 인자는 표시하지 않는다.
- builtin 모듈이 raw 포인터로 버퍼 원소를 쓰는 곳(`reverse`의 `buf[i] = buf[j]`, `Slice.@set_index`의
  `self.ptr[idx] = val`)은 기존 포인터 쓰기 검사를 건너뛴다. 버퍼 표시가 생기며 처음 겹치게 됐고, 프로그램의 쓰기는 쓴
  자리에서 이미 검사했다. 템플릿 인스턴스의 본문은 다른 청크에서 분석되므로 노드의 원본 청크로 판정한다.
- 문구: 루프가 `&&`로 표시한 자리도 있어서, 독점 표시와 겹친 borrow는 'a call or a loop up the stack'으로 쓴다.

### 비용 (ReleaseFast, 3백만 회, 2026-12-22)

| 꼴 | 전 | 후 |
| --- | --- | --- |
| `xs[i] = s` (관리형 원소 쓰기) | 77 ms | 61 ms |
| `xs[i].bump()` (`&&` 원소 수신자) | 30 ms | 46 ms |
| `xs[i].get()` (`&` 원소 수신자) | 30 ms | 30 ms |
| `for xs \|&&e\|` | 31 ms | 31 ms |
| `for xs \|&e\|` | 41 ms | 41 ms |

### 두 번째 리뷰 (2026-12-22)

Fable이 19abbb92에서 새 구멍 일곱을 재현했다. 고친 것은 다섯이고, 아래 목록의 마지막 항목은 그 뒤의 확인에서 더 찾은
것이다. 나머지 둘은 무엇인지 적어 두지 않았다. 같은 커밋(`e9314479`)이 '남은 것'에 더한 두 꼴(호출이 돌려준 slice에
쓰기, `scope` 함수가 인자 아래에서 돌려준 borrow)로 추정한다. 고친 것은 다음과 같다.
- `for rows[0] |&r|`가 순회 대상만 표시해, `v := rows; v[0] = {...}`가 순회 중인 slice를 해제했다(Debug segfault). 이제
  루프도 바깥 slice를 공유로 표시한다(`markOuterSlices`).
- `t, i = &rows[i][0], 1`처럼 같은 문장이 인덱스 지역 변수를 바꾸면, 문장 뒤에 다시 읽는 경로가 다른 원소를 가리켰다.
  이제 `ir.Buffer.local_writes`가 문장이 대입하거나 `&&`로 빌린 지역 변수를 적고, 그런 인덱스를 다시 읽어야 하면 컴파일
  오류다. 인덱스를 숨은 지역 변수에 담는 방법은 평가 순서를 바꿔야 해서 고르지 않았다.
- `|&&x|` 루프 안 람다의 지역 변수가 IR id가 같아 루프 표시로 오인되어 표시가 빠졌다. 이제 `LoopSlice.proc`로 같은
  함수만 본다.
- 다시 읽을 수 없는 slice에 쓰기(`v[k - 1][0].tags = ...`)가 검사 없이 지나갔다. 이제 다시 읽을 수 있는 가장 가까운 바깥
  slice(`v`)로 검사한다. borrow 표시가 경로의 바깥 slice도 표시하므로 사본이 겹친다. 거친 쪽 판정이다.
- 맵 값의 slice(`&m['k'][0][0]`)가 표시되지 않았다. 이제 문자열 상수 인덱스도 다시 읽는 경로로 받는다.
- 세 번째 확인(2026-12-22): 순회 대상이 계산 인덱스 아래면(`for rows[k - 1] |&r|`) 루프가 바깥 slice도 표시하지
  않았다(Debug segfault). 이제 대상을 표시할 수 없어도 바깥은 표시한다. str 변수 키와 계산 키 맵을 거친 쓰기는 구멍으로
  남긴다.

### 남은 것

- 안전 쪽: 원소 하나의 borrow가 slice가 보는 원소 전체를 표시해, 사본의 다른 원소 쓰기도
  panic이다(`first := &xs[0]; rest := xs[1..]; rest[0] = ...`). `&&` 원소 호출은 메서드가 관리형 값을 바꾸지 않아도
  panic이다.
- 비용 추가(두 번째 리뷰 측정): 루프 안에서 원소 borrow를 지역 변수에 담으면 반복당 약 25 ns(표시 push/pop)가 든다. 짧은
  `|&x|` 루프를 여러 번 시작하면 루프당 약 25 ns가 든다.
- 구멍은 다음과 같다. 2026-12-26에 맵 키 아래의 slice(N-226으로 옮김)를 빼고 모두 닫았다('지역 목록의 루프 · 인자
  기록' 절).
  - 호출이나 계산 키의 맵이 돌려준 slice에 쓰기(`id(xs)[0] = v`, `m[key][0] = v`). 바깥 slice가 없다.
  - 문자열 리터럴이 아닌 맵 키 아래의 slice(`&m[key][0][0]`). 키가 문장의 숨은 사본 지역 변수라 다시 읽을 수 없다.
  - `scope` 함수가 인자 아래에서 돌려준 borrow(`first(&rows)`가 `&rows[0][0]`을 돌려줌). 2026-12-23 N-172에서 고쳤다.
  - 상수 · 문자열 · 지역 변수가 아닌 인덱스 아래의 slice(`&xs[f()][0][0]`의 `xs[f()]`).
  - 안쪽 블록에서 바깥 지역 변수에 담은 borrow. 표시가 블록과 함께 끝난다. 정적 오류로 막으면 `if better: best = &xs[i]`
    같은 흔한 코드가 막힌다.
  - `&` 인자로 넘긴 원소를 callee가 다른 사본으로 바꾸는 것. 같은 호출의 `&&` 인자로 바꾸는 꼴은 2026-12-25 N-218에서
    막았고, 값으로 받은 사본 · 전역 변수 · 참조로 바꾸는 꼴이 남았다.
  - 원소를 `&&`로 받은 callee가 그 안을 빌린 채 다른 사본을 쓰는 것.
- 테스트: `memory/slice_share`, `slice_share_range_panic`, `slice_share_copy_panic`, `slice_share_arg_panic`,
  `slice_share_ex_elem_panic`, `slice_share_after_ex_panic`, `slice_share_nested_panic`, `slice_share_loop_panic`,
  `slice_share_ex_loop_panic`, `slice_share_loop_outer_panic`, `slice_share_loop_index_panic`,
  `slice_share_index_change_error`, `slice_share_lambda_loop_panic`, `slice_share_index_expr_panic`,
  `slice_share_map_panic`.

## 루프 캡처를 루프 뒤까지 담기 (2026-12-22, findings N-57)

`for p.* |&x|: prev = x` 뒤 `q.* = {}`가 `prev`의 대상을 해제했다. 루프 표시는 루프와 함께 끝나는데, `prev = x`는 캡처
`x`만 읽어 `keepLocalBorrow`가 자리를 찾지 못했다.

- 결정: 컴파일 오류로 한다. 안쪽 블록의 `prev = &p[i]`(`checkHoldOutlives`)와 전역 리스트의 루프가 이미 오류라 같은
  규칙으로 맞춘다. `l := &p.*`로 먼저 빌리면 표시가 `l`의 borrow가 끝날 때까지 가므로 우회가 한 줄이다.
- 구현: 루프 표시를 캡처의 holder로 적는다(`noteLoopCapture`, `AliasHolder.loop`). 복사(`y := x`) · 일부(`&x.n`) ·
  컨테이너는 기존 출처 추적이 옮긴다. borrow 아래를 도는 안쪽 루프(`for h.xs |&x|`)는 표시가 없어 그 borrow의 holder를
  물려받는다. 람다 캡처도 기존 검사(`holdsMark`)에 걸린다. borrow를 담지 않는 값(`last = z.?.*`)은 보지 않는다.
- 버린 안: 루프 표시를 바깥 블록으로 늘리기. 루프의 숨은 지역 변수(`_ref`, `_mark`)의 블록을 옮겨야 한다. 본문이
  경로(`h.m`)를 바꿀 수 있어 루프 뒤에 다시 읽어 표시할 수도 없다.
- slice 버퍼 표시(`markLoopSlice`)에는 이 규칙을 넣지 않았다. 지역 리스트의 `best = x`는 흔하고, 사본을 거친 변경은 위
  '남은 것'의 구멍이다.
- 테스트 `memory/alias_loop_prebind`, `alias_loop_prebind_panic`, `alias_loop_capture_error`,
  `alias_loop_capture_ref_error`, `alias_loop_capture_lambda_error`, `alias_loop_nested_capture_error`.

## trait 객체 span의 순회 (2026-12-23, findings N-43)

`for d.items() |x|`(`d ^Dyn[Fst]`)의 본문이 다른 참조로 객체를 바꾸면 해제된 버퍼를 읽었다. 0.5.13 재판정에서 "문서화된
한계"가 segfault임을 확인하고 한계 결정을 뒤집었다.

- 결정: 구체 타입과 같은 실행 시간 표시를 둔다. 컴파일 오류는 흔한 유효 코드를 거부하므로 버린다. 대상 크기는 정적으로
  모르지만, `^Dyn[T]`의 둘째 워드가 힙 객체이고 헤더에 타입 id가 있어 실행 시간에 안다(`@dyn_size`).
- 구현: 처음에는 루프만 표시했고(`markLoopTrait`), N-158 ~ N-160을 고치며 아래 절의 호출 표시로 바꿨다.
- `&Dyn[T]` 인자(`f(&h.*)`)는 `&T` 인자와 같이 호출 동안 표시한다(`markCallArgs`). 그래서 `&Dyn` 수신자의 순회는 빌려준
  쪽의 표시가 맡는다.
- 그대로 둔 것: 지역 변수나 대상을 바꿀 수 있는 호출이 trait 결과 borrow를 담는 것과 분기 값의
  순회(`for (if (c) d.items() else ...)`)는 여전히 컴파일 오류다. 같은 실행 시간 표시로 풀 수 있지만 오탐 쪽이라 급하지
  않다.
- 테스트 `memory/alias_trait_span_loop`, `alias_trait_span_loop_panic`, `alias_trait_span_elem_loop_panic`,
  `alias_trait_res_span_loop_panic`, `alias_trait_borrow_arg_panic`.
- 커밋 뒤 보안 리뷰 반영: borrow 추적 전체(`wrappedPlaces` · `scopeReceiver` · `collectPlaces` · `sourceLocals2`)가
  `&Dyn[T]` 변환(`.trait`)을 `&T`처럼 지나간다(`f(W{d: &h.*})`, `use(its(&h.*))`). 테스트 `alias_trait_struct_arg_panic`,
  `alias_trait_scope_arg_panic`, `alias_trait_struct_iter_panic`, `alias_trait_option_iter_panic`,
  `alias_trait_receiver_replaced`, `alias_trait_borrow_values`.
- 리뷰가 찾은, 이 변경 전부터 있던 구멍은 N-158 ~ N-163으로 등록했다.

## trait 호출의 수신자 표시 (2026-12-23, findings N-158 · N-159 · N-160)

루프만 표시하면 두 곳이 비었다. 기본 메서드가 `self.items()`를 도는 동안(N-158)과, 같은 문장의 뒤
피연산자(`d.items()[wipe(h2)]`, N-159)다.

- 결정: `^Dyn[T]` 수신자의 모든 trait 호출이 구체 타입의 `^T` 수신자처럼 객체를 표시한다. borrow를 돌려주는 호출의
  표시는 문장 끝까지 간다. 규칙이 구체 타입과 하나가 되어 루프 전용 표시는 없앴다.
- 구현: `sema_alias.markCallArgs`가 수신자 자리에서 `markTraitReceiver`를 부른다(`Chunk.call_marks`, `endCallMarks`).
  대상 크기는 실행 시간에 헤더로 안다(`@borrow_mark_dyn`). 수신자가 지역 변수가 아니면 숨은 지역 변수에 잡는다. borrow를
  돌려주는 메서드면 프로그램의 지역 변수도 잡아, 본문의 `d = 새 값`이 순회 중인 객체를 해제하지
  않는다(`sema_call.holdTraitReceiver`).
- 순서: 수신자를 읽고, 인자를 평가하고, 표시하고, 부른다. 표시 전에 `sema_move.seqFlush`로 인자를 내리므로 객체를 바꾸는
  인자(`d.put(grow(h))`)는 panic이 아니다. 인자가 수신자 자리를 바꾸면(`d.put('s', swap(&&d))`) 수신자의 복사가 처음
  객체를 잡는다(`seqPushPlaceValue`). `placeRoot`는 참조 지역 변수를 그대로 읽는 피연산자를 참조 뒤가 아니라 지역 변수로
  본다.
- 대가: 요소를 복사해 소유하는 반복 대상(`for []str{d.items()[0]} |x|`)도 문장 끝까지 표시되어, 본문의 변경이 panic이다.
  `^H`와 같다.
- 분기: 인자의 `if` 분기 안 지역 변수는 블록을 분석할 때 id를 받는다. 그 뒤에 수신자를 잡으면 id가 어긋나 내부 오류가
  났다. 이제 블록을 열기 전에 수신자와 관리하지 않는 값을 먼저 잡는다(`sema_move.seqFlushBlock`). 참조 지역 변수를
  읽기만 한 것은 그 지역 변수의 변경으로 세지 않는다(`ir.BorrowRoot.read`). 호출마다 수신자를 복사하던 것이 없어져, 한
  식에 둘 수 있는 호출 수가 구체 타입과 같다.
- `^Dyn[T]`를 값으로 받는 `scope` 함수의 결과(`k := go(d)`)는 메서드의 결과처럼 지역 변수에 담지 못한다. `scope` 인자를
  빌리는 메서드(`d.sel(e.items())`)의 결과를 담으면 그 인자의 자리를 표시한다(`scopeReceiver`).
- `&T` 반환의 주인은 `scope d ^Dyn[T]` 매개변수일 때만 적는다(`isScopeDyn`). 필드(`self.d`)까지 넓히면
  `&self.d.items()[0]`이 검사를 지나간다(N-165의 자리).
- 자동 보안 리뷰 반영: `scope` 인자로 준 `^Dyn[T]`(`go(self.d)`, `viar(&self.d)`, `d.sel(&self.d)`, `go(self.h)`)의
  결과를 반환하면 구체 타입처럼 컴파일 오류다(`deepScopeArg`). `viar(&d)`의 결과를 지역 변수나 객체를 바꿀 수 있는
  호출이 담는 것도 오류다. 값 인자의 복사는 원본으로 되짚는다(`uncopied`). 테스트 `scope_return_trait_args`,
  `scope_return_trait_arg_error` · `ref_arg_error` · `conv_error` · `method_arg_error`, `alias_trait_scope_ref_error` ·
  `ref_arg_error`.
- 받아들인 제약: 분기 앞의 자리 값이 숨은 지역 변수를 하나씩 써서, 한 식에 수백 개면 지역 변수 256개 한도에 먼저 닿는다.
  겹친 `k := d.sel(d.sel(e.items()))`는 안쪽 결과를 지역 변수에 먼저 담으라는 오류다.
- 남은 것(전부터 있었고 구체 타입도 같다. 모두 다음 절에서 고침):
  - `!`를 거친 borrow의 반환(N-161).
  - `scope`로 받은 참조의 결과를 도는 루프와 뒤 피연산자(N-162).
  - `if` 식이 고른 borrow의 뒤 피연산자(N-164).
  - borrow 캡처를 거친 반환(N-165).
- 비용(ReleaseSafe, arm64 macOS, 본문이 덧셈 하나인 메서드를 300만 번): trait 호출은 26 → 74 ns가 됐고, 표시가 있던 구체
  호출은 41 ~ 47 ns다. 본문이 있는 메서드에서는 묻히므로 받아들인다. 2026-12-25에 표시와 해제를 VM 명령으로
  바꿔 `trait/shapes` 벤치의 시간이 절반 아래가 됐다(`project_vm_fast_calls.md`).
- 반환 검사(N-160): `call_trait`의 결과는 수신자나 `scope` 인자를 주인으로 삼는다(`traitCallResult`, `deepRef`).
  `^Dyn[T]` 필드 · 지역 변수의 객체를 빌려 반환하면 구체 타입과 같은 컴파일 오류다.
- 테스트 `memory/alias_trait_self_loop_panic`, `alias_trait_later_operand_panic`, `alias_trait_arg_order`,
  `scope_return_trait`, `scope_return_trait_field_error`, `scope_return_trait_local_error`,
  `scope_return_trait_stack_error`, `alias_trait_branch_args`, `alias_trait_scope_other_arg_panic`,
  `alias_trait_scope_value_error`.
- `scope` 호출 결과의 원소(2026-12-23, push 뒤 보안 리뷰): `go(d)`(`scope d ^E`)는 참조를 값으로 받으므로 스스로
  아무것도 표시하지 않는다. 그 결과의 원소나 원소의 span을 다른 호출이 받으면(`use(&go(d)[0], h)`,
  `use(go(d)[0].span(), h)`, `W{p: &go(d)[0]}`) 그 호출이 대상을 표시한다(`unmarkedPlacesUnder`). 경로를 따라가는
  `tempCallUnder`는 깊이 제한이 없다. 제한이 있을 때는 거기에 걸리면 검사 없이 지나갔다(필드 33단). `isParamRef`는
  `scope` 매개변수와 타입이 다른 borrow 지역 변수(`p := &self.d`)를 매개변수로 보지 않는다.

## `scope` 호출 결과의 나머지 길 (2026-12-23, findings N-161 ~ N-165 · N-167 · N-168)

trait 수신자와 결과의 원소를 막은 뒤에도, 결과에서 값을 꺼내는 길과 표시가 없는 틈이 남아 있었다. 규칙은 둘이다.

1. 표시할 수 있는 자리는 실행 시간에 표시한다(panic). 결과를 담은 지역 변수, 결과를 도는 루프, 값을 받는 호출이 그런
   자리다. `!`의 payload, 필드, unwrap, 임시 지역 변수를 지나 호출까지 따라간다(`tempCallUnder`, `scopeReceiver`,
   `noteTempSrc`). 루프는 값 · `&^T` · `^Dyn[T]` 인자와 내장 `span()`의 대상도 표시한다. `markLoopCalls`는 순회 값 계산
   전후로 나눠 부른다. 자리를 복제하면 인덱스 호출이 두 번 돌 수 있기 때문이다.
2. 표시할 수 없는 틈은 컴파일 오류다. 값으로 받은 참조를 쓰는 `scope` 호출, 내장 `span()`, 분기가 고른 borrow는 뒤
   인덱스 · 인자를 계산하는 동안 표시가 없다. 그 뒤에 스크립트 코드를 부를 수 있는 식이 오면
   거부한다(`checkUnmarkedLater`). 무엇을 바꾸는지는 보지 않으므로 `go(r.h)[go(r.h).len() - 1]` 같은 맞는 코드도
   거부된다. `twos(go(d), set(z))`에 있던 규칙과 같다. 메서드는 수신자를 문장 끝까지 표시하므로 해당하지 않는다.

- 결과가 수신자인 호출의 뒤 인자가 원본 지역 변수를 `&&`로 빌리면 정적 충돌 검사에 걸린다(`ArgBorrows.hold`의
  `scopeCallSource`, N-163).
- 반환 검사는 borrow 캡처와 호출 결과의 일부를 따라간다(`deepRef`, `deepPlace`, N-165).
- 테스트 `memory/alias_result_payload_local_panic`, `alias_loop_scope_*_panic`, `alias_loop_builtin_span_panic`,
  `alias_index_*_error`, `alias_branch_later_index_error`, `alias_scope_result_field_*_panic`,
  `alias_scope_elem_later_arg_error`, `alias_builtin_span_elem_panic`, `scope_return_*_behind_ref_error`,
  `alias_scope_call_valid`.
- `^Dyn[T]`를 값으로 받는 함수는 인자를 소유하고 돌아올 때 해제한다(`^T`는 부르는 쪽이 갖고 있다). 결과가 borrow이면
  부르는 쪽이 참조를 하나 더 문장 끝까지 갖는다(`holdScopeRef`). 표시는 호출 뒤에 시작한다. 함수가 돌아오기 전에 객체를
  바꾸는 것은 맞는 코드다. trait 메서드의 수신자가 아닌 `scope` 인자(`s.sel(d)`)도 같다. 수신자는 `markTraitReceiver`가
  붙잡는다.

## 함수 값 호출의 결과 (2026-12-23, finding N-169)

함수 값 호출(`call_ptr`, `call_union`)은 결과를 인자에 묶지 않는다. 그래서 실행 시간 표시만이 아니라 borrow 검사
전체(지역 변수의 move · append, 지역 변수보다 오래 사는 결과, 반환)를 지나갔다. 직접 적은 함수 타입은 borrow를 반환할 수
없는데(`resolveFuncType`), `g := go`의 추론된 타입은 그 규칙을 지나쳤다.

결정: 함수 값 호출의 결과가 borrow이면 컴파일 오류다. 함수 값을 만드는 것은 된다. 부르는 자리에서 검사하므로 리스트의
원소, 메서드 값(`E.its`), 제네릭 함수가 받은 함수 값에도 걸린다.

- 다른 안: 함수 값의 시그니처(`scope_param_idx`)로 검사 전체를 확장하는 것. 검사 자리 약 20곳이 `Func`를 보고, 직접 적은
  함수 타입에는 `scope`를 쓸 문법도 없다. 필요하면 그 문법과 함께 연다.
- 테스트 `memory/func_value_borrow_result_*`.

## 선언문의 임시가 해제될 때 (2026-12-23, finding N-148)

지역 변수에 담은 borrow는 문장 끝(`endStmtHolds`)에 표시된다. `r := &h.xs[idx(^T{id: 1})]`의 임시 `^T`는 선언의
`popLocals`에서 그보다 먼저 해제되어, 그 `@deinit`이 `h.xs`를 바꿔도 걸리지 않았다.

결정: 문장이 borrow를 지역 변수에 담고(`alias_pending`) 임시의 해제가 스크립트를 돌릴 수 있으면(`destructMayRunScript`),
임시를 표시한 뒤에 해제한다(`keepTemps`, `releaseKeptTemps`). 빌린 자리를 바꾸는 `@deinit`만 panic하고, 상관없는
`@deinit`이나 클로저 임시는 그대로 된다.

- 다른 안: 그런 임시가 있으면 컴파일 오류로 하는 것(`checkNoLaterCall`과 같은 정책). 처음 이렇게 했더니 캡처하는 람다를
  받는 호출의 인덱스와 `^H`를 쓰는 기존 시험 다섯이 거부됐다. 분기 식(`if` · `switch`)은 분기 끝에서 임시를 해제하므로
  이 오류로 남긴다(`markDeinitLater`).
- `holdPointer`가 만든 `_ref`도 센다. 호출이 그 참조를 읽은 자리를 바꾸면(`&h.xs[b.q.swap(b)]`) `_ref`가 마지막
  참조다(코드 리뷰에서 발견).
- `for`가 도는 분기 식의 임시도 같은 오류다(`markLoopBranches`).
- 대가: 미룬 임시는 블록이 끝날 때까지 지역 변수 번호를 차지한다. 그런 문장이 약 125개를 넘는 함수는 지역 변수 256개
  한도에 걸린다(전에는 약 250개).
- `scope h ^H` 함수의 `return &h.xs[qn(^Q{n: 1})]`는 아래 절(N-170)에서 다룬다.
- 테스트 `memory/alias_local_temp_*`, `memory/alias_loop_branch_temp_deinit_error.cy`.

## 빌림을 반환할 때의 해제 (2026-12-23, finding N-170)

`return`은 값을 계산한 뒤 함수의 지역 변수와 임시를 해제한다. 참조를 값으로 받는 `scope h ^H` 함수는 부르는 쪽이 대상을
표시하지 않는다. 그래서 그때 `@deinit`이 `h.xs`를 바꾸면 반환한 borrow가 해제된 메모리를 가리켰다. borrow를 담은 지역
변수(`return r`)의 표시도 더 오래된 지역 변수보다 먼저 풀렸다.

결정: borrow를 담은 값의 `return`은 두 가지를 한다.

1. 해제가 스크립트를 돌릴 수 있으면 참조 뒤 자리와 관리형 slice의 원소를 표시한다(`holdReturn`).
2. 반환값이 기대는 표시만 다른 지역 변수를 모두 해제한 뒤에 푼다(`destructBeforeMarks`). 반환값이 기대는 표시는 새로
   만든 것, 값의 출처 지역 변수가 지닌 것(`return r`, `return &s[1]`), trait 메서드 호출이 만든 것이다.

같은 `return`의 뒤 호출이 자리를 바꿀 수 있으면(`return P{p: &h.xs[0], k: wipe(h)}`) 선언문처럼 컴파일 오류다.

- 출처는 옮겨 나간 지역 변수(`return w`), 리터럴 · 옵션 · 분기 안의 값, span의 원소까지 따라간다(`valueLocal`,
  `sourceLocals2`). 지역 변수에 담은 `r := &s[1]`도 이제 `s`가 빌린 자리의 표시를 지닌다. 분기 안의 trait 메서드 호출은
  분기와 함께 표시가 끝나므로 객체를 다시 표시한다(`collectUnheld`).
- 추적은 `return` 밖에서도 같다. 분기 안의 리터럴(`if (c) W{p: h.at(1)} else ..`), 옵션 변환(`?W(W{p: r})`), borrow를 담은
  벡터의 복사 순회(`for v |x|`)를 따라간다. span에서 복사한 값(`P{p: r, k: s[1]}`의 `k int`)과 span의 원소인 원시 포인터는
  borrow로 치지 않는다.
- 다른 표시는 지역 변수의 순서대로 풀린다. 첫 판은 모든 표시를 미뤘다. 그랬더니 함수가 자기 객체를 빌려 읽기만
  해도(`d := ^Db{..}`, `return &h.xs[d.first().*]`) 그 객체의 `@deinit`에서 panic했고, 해제된 주소가 다시 쓰이면
  상관없는 객체의 변경도 막았다.
- 뒤 호출이 순수해도 오류다(`k=sq(3)`). 선언문의 규칙과 같다. 호출을 앞 문장으로 옮긴다.
- `switch`의 `|&x|` 캡처, 관리형 slice 원소와 뒤 호출 · 부르는 쪽은 아래 절(N-171, N-172)에서 다룬다.
- 다른 안: 부르는 쪽이 `^H` 인자의 대상을 호출 동안 표시하는 것. 함수가 `h`를 바꾼 뒤 borrow를 반환하는 정상 코드가
  panic한다.
- 오류로 나가는 길(`f()!`)은 borrow를 반환하지 않으므로 그대로다.
- fiber가 그 `@deinit`에서 취소되면 남은 지역 변수와 표시를 pad가 해제한다(끝난 지역 변수는 `.dead`로 두고 `return` 뒤에
  되돌린다).
- 테스트 `memory/alias_return_*`, `concurrency/scope_return_borrow_cancel.cy`.

## `switch` 캡처와 `scope` 호출이 빌린 슬라이스 원소 (2026-12-23, findings N-171 ~ N-172)

`switch`의 borrow 캡처와 `scope` 호출의 결과가 가리키는 자리에는 실행 시간 표시가 없었다.

결정:

- borrow 캡처(`|&x|`, borrow를 담은 payload의 복사)가 있는 case는, 순회가 control의 borrow에 거는 것과 같은 표시를 case
  안에 건다(`collectCaptureMarks`로 모아 `markCapture`로 만든다). 다른 case는 control을 바꿀 수 있어야
  하므로(`case .n |n|: b.c = ...`) control이 아니라 case에 건다.
- 표시는 캡처를 마지막으로 적은 문장 뒤에 풀린다(`addCaptureEnd`). 본문에 적지 않은 캡처는 표시하지 않는다. `switch`
  식이 캡처의 borrow를 값으로 내면 받는 지역 변수가 payload를 다시 표시한다(`noteCaptureValue`).
- `scope` 호출의 결과는 인자가 빌려 준 관리형 slice의 원소를 표시한다(`collectArgSlices`). 함수 안을 보지 않으므로 결과
  타입이 들어 있을 수 있는 원소 타입만 고른다(`mayHold`). 리터럴 인자(`pick(W{p: &rs})`)와 순회(`for items(&rs)`)도 같다.
- 표시는 문장이 끝날 때 생긴다. 그래서 원소의 borrow 뒤에 호출이나 변경이 있는 문장은 컴파일 오류다. 참조 뒤 자리의
  규칙(`checkNoLaterCall`)을 그대로 쓴다.
- 값으로 받은 `scope` 매개변수의 메모리를 가리키는 borrow는 반환할 수 없다. 전에는 직접 적은 필드(`return &w.x`)만
  막았다. 이제 원소 · 옵션 payload를 가리키는 것과, 지역 변수 · 리터럴 · 분기 · 순회 캡처를 거친 것까지
  막는다(`valueDeep`이 `borrow_deep`과 같은 길로 나른다). 매개변수가 담은 borrow와 span은 그대로 반환된다.
- 다른 안: 값 인자의 지역 변수를 결과의 주인으로 삼아 복사본을 살려 두는 것. 임시 인자(`pick(mk())`)에는 주인이 없다.
  함수 안의 매개변수 복사본은 호출과 함께 해제되어, 원본이 버퍼를 나눠 가질 때만 우연히 맞다.
- 비용: 참조 뒤 control에 borrow 캡처가 있는 `switch` 한 번에 약 15 ns(표시 하나)가 더해진다. `&T`로 받은 control은
  표시가 없어 그대로다.
- 대가: 뒤 호출이 순수하거나 리스트가 한 번도 복사되지 않은 지역 변수여도 오류다. 결과가 다른 필드를
  가리켜도(`t.count()`) 타입으로 고른 표시라 복사본의 원소 변경이 panic한다. 부르는 쪽은 함수 안을 보지 않는다.
- 남은 것: 옵션 · choice · 벡터 · 맵 안의 관리형 slice를 빌려 준 `scope` 호출(N-174), borrow를 담은 리터럴을 바로
  `switch`하거나 도는 것(N-175).
- 남은 것: 원소를 `&` 인자로 직접 넘기는 동안(`go(&rs[0][1])`, `add(pick(&rs), chg())`)은 표시하지 않는다(위 절의 한계와
  같다).
- 테스트 `memory/alias_switch_capture_*`, `memory/slice_share_scope_*`, `memory/slice_share_later_call_*`,
  `memory/scope_return_value_*`.

## 숨은 지역에 담긴 span의 원소 (2026-12-24)

`one(&g.xs.span()[0])`은 span을 `_temp`에 먼저 담고, 호출을 표시할 때 그 초기값 안의 `g.xs`를 찾는다. 전에는
`holdPointer`가 초기값의 `g`를 나중에 선언되는 `_ref`로 바꿔 코드 생성이 실패했다('the code generator does not cover
`address_of`'). 지역 변수 `h`는 옮길 포인터가 없어 문제가 없었다.

- 이미 선언된 숨은 지역 변수의 초기값에 있는 자리(`BorrowedPlace.declared`)는 바꾸지 않고, 경로를 복제해 참조를 한 번 더
  읽는다(`anchorOf2`).
- 두 번 읽을 수 없는 경로는 컴파일 오류다(`readsTwice`). 프로그램의 호출, 계산한 인덱스, 값을 소유하는 키, `hash` ·
  `==`를 정의한 키의 맵이 여기에 든다. 값을 소유하는 키는 `@index_addr`가 키를 값으로 받아 첫 읽기가 놓는다.
- 두 읽기 사이에 참조를 바꾸는 코드는 `later` 검사가 막는다. 이 검사에서 빠져 있던 것을 채웠다.
  - 프로그램이 정의한 `@init` · `@index` · `@index_addr`(`definedByProgram`).
  - `hash` · `==`를 정의한 키의 맵 조회와, 타입 인자가 프로그램의 코드를 부를 수 있는 내장 `@` 함수(옵션 · 구조체의
    `==`인 `@eq`, `Display`의 `str(x)`, `Set[K]{...}`, `noteScriptCall`).
  - 값 옵션의 payload(`refAnchored`).
- 암시적 복사(`@copy`)는 타입 인자가 아니라, 복사가 닿는 값에 프로그램의 `@copy`가 있는지로 본다(`copyRunsProgram`).
  복사가 닿는 값은 필드, 옵션 · choice · result의 payload, `[N]T`의 원소다. 타입 인자로 보면 참조만 복사하는
  `k := d.sel(e.its())` 같은 맞는 코드가 거부된다.
- 맵 값을 `scope` 호출에 빌려 줄 때(`one(via(&g.m[s]))`) 값을 소유하는 키가 두 번 해제됐다. 키를 복사해서 읽는 것으로
  고쳤다(`holdScopeKeys`). 표시는 호출보다 먼저 경로를 읽는다: 지나온 참조(`lastHopRef`), 참조의
  대상(`ScopeReceiver.target`), trait 객체(`markDyn`). 키를 숨은 지역 변수 `_key`에 담고, 경로의 키 인자는 그 복사가
  된다(`copiedKey`). `takeGlobal`이 쓰던 `sema_move.holdPlaceKeys`를 그대로 쓴다.
  - 경로가 키 뒤에서 참조를 지날 때만 담는다(`takesKey`). `g.v[s].name`처럼 값이 맵 안에 있으면 표시가 컨테이너만
    읽는다.
  - `^T`나 함수인 키는 부르는 쪽이 해제하므로(`ownOrManageArg`) 복사하면 샌다. `holdPlaceKeys`도 복사하지 않게 고쳐,
    `takeGlobal`에 있던 같은 누수(`G[p].append(f())`)가 없어졌다.
  - 원소의 주소를 지역 변수에 한 번만 담는 방법(`holdScopeRef`가 계산한 인덱스에 쓰는 것)은 버렸다. 경로에서 컨테이너가
    사라져, 맵 자체를 바꾸는 것을 막는 표시와 전역 버퍼 검사가 맵을 찾지 못한다.
- 남은 것(이 변경 전부터 있음, 재현은 `docs/study/repro/n179_*` ~ `n181_*`):
  - N-179: 계산한 인덱스로 `^T` 원소를 빌려 주면(`swap(&es[i - 1])`) `holdScopeRef`가 원소의 주소를 담아 컨테이너 `es`를
    표시하지 않는다. 그 함수가 `es = {}`를 하면 해제된 메모리를 읽는다. 결과를 도는 `for`도 같다. borrow를 돌려주는
    함수만 그렇고, `int`를 돌려주는 함수는 panic한다. 인덱스를 지역 변수에 담으면(`j := i - 1`) panic하고, 원소를
    담으면(`e := es[i - 1]`) 안전하다.
  - N-180: `r := via(&j.n)`은 `j.n`만 표시하고 그 대상은 표시하지 않는다. `collectPlaces`가 둘을 같은 노드로 적고,
    `holdPending`이 노드만 비교해 하나로 본다. 뒤에 다른 이름으로 바꾸면(`j2 := j`, `j2.n.xs = {}`) `r`이 가리키는
    메모리가 해제된다. 지역 변수 `j`로 바꾸는 `j.n.xs = {}`는 컴파일 오류다. `n := j.n; r := via(&n)`은 대상을 표시한다.
  - N-181: `h.hm[k] += 1`은 `hash`를 정의하고 메모리를 소유하는 키의 복사를 실행마다 하나씩 해제하지 않는다('Memory
    leak: 1 heap object ...'). 값의 필드(`h.hm[k].n += 1`)도 같다. 맵이 참조 뒤나 전역 변수에 있을 때만 그렇고, 지역
    변수인 맵, `str` 키, 문자열 리터럴로 만든 키(`K{s: 'a1'}`)는 괜찮다. `h.hm[k] = h.hm[k] + 1`은 새지 않는다.

## 지역 변수의 `^T`를 `&T`로 빌려 줄 때 (2026-12-25, finding N-216)

`^T`를 `&T` 자리에 주면 `sema_lit.semaFitTarget`이 비트 그대로 `&T`로 바꾼다. 이 변환이 빌림의 주인을 남기지 않아, 지역
변수 `r`을 넘긴 `show(r, &&r)`와 `var o &T = r` 뒤의 `r = ...`이 배타성 검사를 피하고 해제된 객체를 읽었다.

- 결정: 변환하는 참조가 지역 변수면 그 지역 변수를 주인으로 적고, 배타 빌림이 살아 있는지도 본다. `&r.*`와 같은 규칙이고
  같은 오류가 난다.
- 필드 · 원소 · 전역 변수 · 빌림 뒤의 `^T`는 그대로 둔다. 이 문서의 표시가 호출이나 변수의 수명 동안 참조를 쥐고 있어서,
  자리를 바꿔도 객체가 산다. 정적 규칙까지 걸면 되던 프로그램(`put(self.r, &&self.k)`)이 막힌다.
- 배타 빌림을 든 값을 인자로 만들면(`show(&r.*, V{p: &&r})`) `&&r`을 바로 넘긴 것처럼 다른 인자의 빌림과 견준다
  (`ArgBorrows.checkMadeValue`, `sema_borrow.exOverlap`).
  - 두 자리의 경로(필드, 상수나 변수 인덱스)를 뿌리 변수부터 비교한다(`PlacePath`). 한쪽이 다른 쪽의 앞부분이면
    겹치고, 갈리면 겹치지 않는다. 갈린 뒤에 둘 다 `^T`를 지나면 같은 객체일 수 있어 겹친다고 본다.
    `HashMap`의 두 키는 비교 함수가 같다고 볼 수 있어 상수라도 겹친다고 본다.
  - 빌림의 복사본(`l2 := l`)은 원본과 같은 뿌리로 본다(`borrowAlias`).
  - 변수에서 읽은 배타 빌림(`V{p: w}`)은 그 빌림을 거친 자리(`&w[0]`)하고만 겹친다. 다른 빌림과는 만들 때 견줬다.
  - `if` 식이나 `?else`의 결과는 숨은 지역 변수라 자리를 모른다. 주인이 같으면 거부한다.
- 리터럴 하나가 같은 자리의 배타 빌림과 다른 빌림을 함께 들면(`P{o: r, p: &&r}`) 오류다(`addLiteralPart`). 겹치는지
  모르는 `if` 식, 변수 인덱스, `scope` 호출의 결과는 다음 절의 규칙으로 막는다.
  `T{p: &xs[i], n: bump(&&i), q: &&xs[i]}`는 `i`가 사이에 바뀌어도 같은 원소로 보고 막는다.
- `s.start(f, {r, V{p: &&r}})`의 배타 빌림도 센다.
- 버린 안: 첫 필드 번호만 견주기. `emit(Out{p: &&self.bf.buf}, &self.bf.name)`처럼 맞는 프로그램을 막았다.
- 버린 안: 지역 변수의 참조도 실행 때 쥐기. `f(r)`은 가장 흔한 호출이라 부를 때마다 참조 계수와 표시가 붙는다.
- 테스트 `memory/ref_as_borrow`, `memory/ref_as_borrow_arg_error`, `memory/ref_as_borrow_local_error`,
  `memory/ref_as_borrow_ex_value_error`, `memory/ref_as_borrow_ex_if_error`, `memory/ref_as_borrow_one_value_error`,
  `memory/ref_as_borrow_through_error`, `memory/ref_as_borrow_copy_error`.

## 리터럴에 든 두 빌림이 겹칠 수 있을 때 (2026-12-25, finding N-217)

처음에는 확실히 겹칠 때만 막았다. 그래서 `P{o: r, p: if (c) &&r else &&q}` · `P{o: &xs[0][0], p: &&xs[i]}` ·
`P{o: at(&xs), p: &&xs}`를 받은 함수가 `p`로 바꾼 뒤 `o`에서 해제된 메모리를 읽었다.

- 결정: 배타 빌림과 다른 빌림의 주인이 같고 자리가 겹치지 않는다고 말할 수 없으면 컴파일 오류다. 인자끼리 견주는
  `ArgBorrows.checkMadeValue`와 같은 규칙이다. 주인은 그 부분의 주인과, 그 부분을 분석하며 `borrow_pending`에 적은 다른
  주인들이다(`sema_borrow.LiteralPart`, `sharedOwner`).
- 대가: 겹치지 않는 `O2{p: &&g[i], q: &&g[j]}`, `O2{p: &&m['a'], q: &&m['b']}`, 다른 필드를 돌려주는 `scope` 호출이 낀
  리터럴도 오류다. 서로 다른 필드, 서로 다른 상수 인덱스, 주인이 다른 빌림은 된다.
- 튜플 · 벡터 · 부분 벡터 · 구조체 리터럴이 모두 같은 검사를 쓴다. 부분 벡터(`[..2]&&T{&&a, &&a}`)는 전에 아예 검사하지
  않았다.
- 테스트 `memory/literal_borrow_overlap`, `literal_borrow_if_error`, `literal_borrow_index_error`,
  `literal_borrow_scope_error`, `literal_borrow_vector_error`, `literal_borrow_partial_error`.

## 버퍼를 나눠 가진 슬라이스를 한 호출에 넘길 때 (2026-12-25, finding N-218)

`ys := xs; show(&ys[1][0], &&xs[1])`에서 `ys`와 `xs`는 주인이 달라 정적 검사를 지나고, 함수가 `xs[1]`을 바꾸면
`&ys[1][0]`이 해제된 메모리를 가리켰다. 범위(`&xs[1..2][0][0]`), 필드의 리스트, 전역 변수의 사본도 같다.

- 결정: 배타 빌림을 주는 인자가 있는 호출에서만 인자들의 빌림을 모아 서로 견준다(`sema_alias.checkArgBorrows`). `&`
  인자를 늘 표시하는 안은 `xs[i].get()`을 3배 느리게 해서 버렸는데(위 절), 배타 인자가 있는 호출은 드물다.
  1. 인자마다 빌림을 모은다(`ArgBorrow`). 리터럴의 필드(`L{p: &&xs[1]}`), `if` 식, `scope` 호출의 결과, 함수가 받은
     `&&T`와 그것을 든 구조체도 본다. 빌림마다 빌린 자리와 거기까지 가며 지난 slice의 칸을 적는다(`ArgRange`,
     `ys[1][0]`은 `ys[1][0]`과 `ys[1]`).
  2. 한쪽이 배타인 쌍을 호출 직전에 `@borrow_overlap`으로 견준다. 겹치면 'Cannot pass an exclusive borrow of `xs[1]`
     together with a borrow of `ys[1][0]`, which shares its memory, because the function could free what the borrow
     points to.'로 panic한다.
  3. 배타 빌림의 대상에서 같은 타입의 slice로 이어질 수 있으면(`exclusiveLeads`, 예: `ys`의 사본을 든 `w`의 `&&w`) 공유
     빌림을 호출 동안 표시한다. 인자끼리의 표시라 새로 넣을 때는 견주지 않는다(`@borrow_push`의 `unchecked`).
- 거름: 타입으로 보아 겹칠 수 없는 쌍과(`mayOverlap`), 바꿔도 해제할 것이 없는 배타 빌림(`&&int`)은 견주지 않는다.
  `add(&xs[i], &&n)`과 `note(&xs[i], &&lines)`는 비용이 그대로다.
- 단위는 자리다. `f(&ys[0][0], &&xs[1])`과 같은 벡터의 다른 원소는 된다. 계산한 인덱스(`ys[i + 1]`)와 맵의 키는 숨은
  지역 변수에 담아 두 번 읽는다(`holdIndexes`). 경로를 다시 읽을 수 없으면 읽을 수 있는 가장 가까운 바깥 버퍼 전체로
  견준다(`leadRange`). 함수를 부르는 인덱스와 `if` 식의 갈래가 그렇다. 갈래의 경로는 고르지 않은 쪽의 인덱스가 범위를
  벗어날 수 있어 읽지 않는다. 그래서 이런 호출은 안전해도 panic할 수 있다.
- 배타 인자는 가장 가까운 slice로 기존 표시와 견준다. 벡터의 인덱스를 다시 읽을 수 없으면(`xs[0].v[idx[k % 2]]`) 그
  벡터가 든 원소로 견준다. 처음에는 이 꼴의 검사를 건너뛰어 전에 막던 해제 후 읽기가 통과했다(커밋 보안 점검).
- 버린 안: 빌린 자리를 전체 표시 표에 넣고 배타 인자를 그 표와 견주기. `scope` 결과가 자기 인자의 표시와 부딪치고
  (`c0(cell(&&ds[1], 0))`), 함수가 받은 `&&self.out`이 빌려준 쪽의 표시와 부딪쳐 되던 코드가 panic했다. 버퍼 전체를
  표시하는 안은 `f(&xs[1], L{p: &&xs[0]})`까지 막았다.
- 검사는 호출 앞의 문장이라, 빌림 인자 안의 호출(`f(slot(&&its, &&others), &others[0])`)보다 먼저 돈다. 앞 인자의 코드가
  바꿀 수 있는 경로는 인덱스를 다시 읽지 않고 버퍼로 견주며, 표시하지 않는다(`ArgBorrow.after_code`, `steadyPath`).
  처음에는 다시 읽다가 되던 코드가 'The index 0 is out of bounds.'로 panic했다.
- `if` 식의 값은 그 갈래가 쓴 빌림만 본다(`Local.branch_created`). 문장이 쓴 빌림을 모두 봤을 때는 다른 인자의 빌림이
  섞여, 버퍼를 나눠 쓰지 않는 호출도 panic했다.
- 원소 쓰기는 인덱스가 상수 · 지역 변수 · `xs.len()`과 그 계산이면 원소 하나의 범위로 검사한다(`checkSliceIndexWrite`).
  전에는 버퍼 전체였다. 지역 변수와 루프는 버퍼 전체를 표시하므로 결과가 같고, 3의 표시만 원소 단위로 갈린다. 앞 인자가
  코드를 돌리면 `n.len()`은 검사와 호출 사이에 바뀔 수 있으므로 버퍼 전체로 검사한다(`checkSliceElemWrite`의
  `after_code`). 처음에는 그대로 읽어서 `put(pick(&o), &&xs[n.len()])`이 범위 밖의 자리를 견주고 통과했다(커밋 보안
  점검). 그래서 `rows := db.rows`를 돌며 `db.put(&rows[i], i + 1)`을 부르는 코드가 된다. 안쪽 slice의 다른
  원소(`db.g[0][0]`이 빌려진 동안의 `db.g[0][1] = v`)는 아직 panic한다. 계산한 인덱스를 거친 빌림은 바깥 slice만
  표시하므로, 쓰기도 바깥 칸을 함께 견줘야 한다.
- 비용(ReleaseSafe, 호출당): 두 리스트의 원소를 바꾸는 `swap(&&xs[i], &&ys[i])`는 26 → 36 ns, 한쪽이 `&`면 23 → 31 ns.
  그릇을 `&&`로 받는 메서드에 같은 타입의 원소를 넘기면(`l.add(&xs[1][0])`) 약 10 ns가 는다.
  원소와 관계없는 배타 인자는 그대로다. 벤치 전체와 컴파일 시간은 차이가 없다.
- 남은 것(N-221): 공유 빌림이 slice를 든 그릇이고 배타 빌림이 그 원소인 것(`f(&ys, &&xs[1])`), 함수가 받은 빌림을
  다시 넘기는 것(`fn via(o &It, xs [][]It): show(o, &&xs[1])`), 맵의 원소를 `if` 식으로
  고른 것, 앞 인자가 코드를 돌리고 뒤 인자의 경로를 그 코드가 바꿀 수 있는 것. 첫째를 막으면
  `items := self.items; self.update(&&items[i])` 같은 흔한 코드가 panic한다. 배타 인자가 없는 호출에서 함수가 값으로
  받은 사본, 전역 변수, 참조로 바꾸는 것도 남았다(위 '남은 것').
- 겹친 호출(`eat(pick(&o), put(&&xs[n.len()]))`)도 같다. `pick`의 결과는 빌림이라 미리 계산하지 못하는데, 안쪽 호출의
  검사는 그보다 먼저 돈다. 대기 목록에 그런 인자를 적어 두고(`sema_move.seqPushLate`, `lateCode`), 있으면 인덱스를 미리
  읽지 않는다. 공유 빌림의 표시(3)도 두지 않는다. 표시한 호출은 자기 문장이 되어(`endCallMarks`) 바깥의 앞 인자보다
  먼저 실행되기 때문이다(`lateChanges`). 처음에는 이것을 몰라서, 사본이 없는 평범한 코드도 다른 원소를 바꿨다. 재리뷰가
  찾았고, 왼쪽부터 계산한 정답과 견주는 무작위 시험으로 확인했다. 대신 이런 안쪽 호출에서 3이 막던 꼴은 놓친다(N-221).
- 검사는 문장이라 값 인자를 먼저 계산하게 한다(`seqFlush`). 그것이 앞의 빌림 인자를 앞지르면
  (`link(first(&o), &&row, second(), &zs[0])`) 새 검사를 두지 않고 전의 검사만 한다(`sema_move.flushReorders`).
- 인덱스인 지역 변수는 문장이 이름을 대지 않아도 바뀐다. 앞 문장이 만든 빌림(`b := &&k`)이나 raw pointer(`p := *k`)를
  넘길 때다. 처음에는 이 문장이 쓰는 변수만 봐서 `eat(first(&o, b), put(&o, &&xs[k]))`의 검사가 바뀌기 전의 `k`를
  썼고, `eat(&zs[k], turn(&zs[0], &&ls[0], b))`는 바뀐 뒤의 원소를 넘겼다(커밋 보안 점검). 빌려 준 적이 있는 변수를
  모두 바뀐다고 보면 안 된다. 쓰지 않는 빌림이 있다는 까닭만으로 검사가 빠지고, 맞는 코드가 panic한다(리뷰). 그래서
  검사와 읽기 사이에 도는 코드가 무엇을 받는지를 본다(`sema_alias.localChanged`). 그 변수의 빌림, 그 변수를 빌린 값,
  raw pointer 가운데 하나를 받을 때만 바뀐다고 본다. `&int`로도 값을 바꿀 수 있으므로 공유 빌림도 센다.
  넘겨준 빌림은 `move b`로 옮긴 변수, 나중에 담은 빌림(`h.k = &k`), 클로저가 잡은 빌림까지 따라간다(`borrowsLocal`).
  람다 안의 지역 변수는 바깥 변수와 번호가 겹치므로, 람다가 끝나면 그 기록을 지운다(`dropProcBorrows`).
- 뒤 인자가 바꿀 수 있는 값은 검사를 버리지 않고 제 차례에 숨은 변수에 담는다(`sema_move.holdLateValues`). 제자리에
  남는 빌림 인자(`&zs[k]`)의 인덱스와, 빌림을 든 리터럴의 값 필드(`P{o: &zs[0], n: k}`)가 대상이다. 처음에는 순서가
  걱정되면 검사를 뺐는데, 그러면 바뀌지 않는 `k % 2`가 앞에 있다는 까닭만으로 해제 후 읽기를 놓쳤다(리뷰). 검사를
  빼는 것은 앞에 코드를 돌리는 빌림 인자가 있을 때뿐이다(`flushReorders`, N-221). `if` 식 같은 블록 앞에서는 블록이
  무엇을 바꿀지 아직 모르므로 모두 담는다. 블록을 분석한 뒤에는 지역 변수 번호가 정해져 더할 수 없다.
- 검사 앞에서 이미 계산이 끝난 인자는 세지 않는다(`CodeEnd.from_writes`). `next(&&i) + put(same(&z), &&self.rows[i])`가
  다른 원소인데도 panic했다.
- 새 변수의 초기값(`v := show(&ys[0], &&xs[0])`)에서도 검사가 호출보다 먼저 돌아야 한다. 선언 문장을 먼저 넣고 초기값을
  거기에 붙이는데, 검사는 지역 변수를 만들지 않는 문장이라 초기값 뒤로 밀렸다. 해제된 값을 쓴 다음에야 panic했다(리뷰).
  선언 뒤에 문장이 하나라도 붙었으면 초기값을 따로 넣는다(`ir.Buffer.isLastStmt`).
- 내장 인덱스로 찾는 수신자의 인덱스가 코드를 돌리면(`zs[f()].add(show(..))`) 인덱스는 이미 따로
  담으므로 순서가 바뀌지 않는다. 처음에는 이것도 순서가 바뀌는 것으로 보고 검사를 뺐다. raw pointer 인자(`*zs[f(&&k)]`)의 인덱스도 제 차례에 계산한다.
- `parse()!`가 결과에서 꺼낸 값은 새 값이라 먼저 담을 수 있다(`sema_move.isTempValue`). 자리로 보면 뒤
  인자를 코드가 도는 인자 뒤의 것으로 여겨 맞는 코드가 panic한다.
- 빌림을 담지 않는 값의 대입(`r = both(Two{o: same(&zs[0]), a: &&xs[0]})`, `r int`)은 인자의 빌림을 변수에 남기지 않는다.
  전에는 'Take the borrow in a statement of its own'으로 끝나는 오류였다.
- 바깥 호출의 앞 인자가 바깥 리스트의 인덱스를 바꾸면(`eat(first(&o, &&k), put(&o, &&vs[k].t[0]))`) `vs[k].t`가 아니라
  `vs`를 검사한다(N-224).
- 전역이나 배열에 담아 둔 raw pointer로 인덱스를 바꾸는 것은 보지 못한다. 거꾸로, 사이의 코드가 인덱스와 관계없는
  raw pointer를 받으면 버퍼 전체로 검사한다. raw pointer가 무엇을 가리키는지는 컴파일러가 모른다.
- 한계: 앞 인자가 코드를 돌리면 `self`를 지난 길이(`&&self.rows[self.rows.len() - 1]`)는 바뀌지 않는다고 볼 수 없어 버퍼
  전체로 검사한다. 그 리스트의 다른 원소가 빌려져 있으면 맞는 코드도 panic한다. 인덱스를 지역 변수에 담으면 된다.
  사이의 코드가 정말 인덱스를 바꾸면 다른 원소여도 같은 까닭으로 panic할 수 있다.
- 지역 변수가 계산한 인덱스를 거쳐 안쪽 slice의 원소를 빌린 것(`o := &ys[k + 0][0]`)은 전부터 놓친다(N-222). 바깥
  slice만 표시하는데 쓰기는 안쪽 slice만 견준다.
- 테스트 `memory/slice_share_arg`, `slice_share_arg_*_panic`.

## `scope` 호출의 인자와 계산한 인덱스 (2026-12-25, findings N-179 · N-180 · N-190 · N-222)

등록부 '빌림의 열린 구멍' 절의 넷이다. 모두 전부터 있었다.

- N-190: 빌림을 돌려주는 호출을 지나는 경로를 `args[0]`만 따라갔다. 이제 `scope` 인자를 따라간다
  (`sema_borrow.borrowSource`). `scope` 매개변수가 없는 함수(옵션 변환)만 첫 인자다. `placeThroughShared`,
  `borrowsIntoUnmarkedBranch`, `storesManagedGlobal`이 같은 함수를 쓴다.
- N-180: `holdPending`이 한 문장의 표시를 노드로만 합쳤다. `via(&j.n)`의 자리 `j.n`과 그 대상 `j.n.*`은 노드가 같아
  대상의 표시가 빠졌다. 이제 자리까지 견준다(`samePath`). `_multi`를 거친 같은 빌림은 자리도 같아 한 번만 표시한다.
  - 대상의 경로에 맵 키가 있으면(`via(&g.m[s])`) 표시가 문장 뒤에 키를 다시 읽는다. 키를 담은 `_key`를 표시 뒤까지
    남기고(`keepTemps`, `isKeptKey`), `livePlace`가 읽을 때마다 복사하는 그런 키(`copiedKey`)로 찾는 원소를 받는다.
    다른 인덱스 경로는 전처럼 다시 읽지 않는다. `r := &hs[0].xs[0]`, `r := first(&es[i])`, `r := first(&es[i - 1])`는
    모두 N-16의 오류다. 처음에는 숨은 지역 변수인 키를 모두 받아서 `es[i - 1]`만 되고 `es[i]`는 오류였고, 표시가 리스트
    전체에 걸려 다른 원소를 바꿔도 panic했다(리뷰).
- N-179: `holdScopeRef`가 계산한 인덱스의 원소 주소를 `_ref`에 담아 경로에서 컨테이너가 사라졌다. 이제 인덱스를
  담는다(`sema_move.holdPlaceKeys`). 경로가 다시 읽을 수 있게 되면 끝나고, 아니면(호출이 찾는 자리) 전처럼 참조를 담는다.
  - 같은 절 위에서 버린 방법(원소 주소를 한 번 담기)이 이 구멍의 원인이었다. 인덱스를 담으면 컨테이너가 남는다.
- N-222: 지역 변수가 계산한 인덱스를 거쳐 안쪽 slice의 원소를 빌리면 `holdSliceBuffers`가 바깥 slice만 표시했다.
  쓰기는 가장 가까운 안쪽 slice만 견주므로(`checkSliceIndexWrite`) 사본으로 하는 쓰기를 놓쳤다.
  - 결정: 빌림을 지역 변수에 담는 문장은 그 경로의 계산한 인덱스를 숨은 지역 변수 `_index`에 먼저 담는다
    (`holdElemIndexes`). 선언, 지역 변수 대입, 다중 대입 · 선언, 필드 대입, `if` · `while` 캡처가 부른다. `_index`는
    문장 끝의 표시가 읽을
    때까지 남는다(`keepTemps`). 다중 선언의 숨은 지역 변수는 블록 끝까지 남으므로 이름으로도 받는다(`livePlace`).
  - 순서: 바깥 인덱스부터 쓴 순서대로 계산한다. 그 앞의 대기 중인 피연산자는 먼저 계산한다(`seqFlush`). 리터럴과
    호출은 빌림을 든 피연산자를 모두 쓴 순서대로 따라간다(`holdElemIndexesIn`). 앞 피연산자가 제자리에서 코드를
    돌리면(`W2{a: elem(&ys[0][0]), b: &ys[k + 1][0]}`의 `elem`) 뒤 인덱스를 앞당길 수 없으므로 컴파일 오류다:
    '`ys[k + 1][0]` borrows into the elements of a list at a computed index after an operand that runs code, ...'.
    빼먹고 표시하지 않던 것을 오류로 바꿨다. 호출 인자 `W{n: f(), p: ...}`의 `f()`는 앞서 숨은 지역 변수에 계산되므로
    제자리 코드가 아니다.
  - 처음에는 다른 피연산자가 상수나 지역 변수일 때만, 다음에는 빌림을 든 피연산자가 하나일 때만 따라갔다. 리뷰가
    `W{p: &ys[k + 0][0], n: z + 1}`을, 커밋 보안 점검이 `W2{a: &ys[k][0], b: &ys[k + 1][0]}`을 찾았다. 둘 다 표시
    없이 지나갔다.
  - 비용: 남겨 둔 숨은 지역 변수는 블록 끝까지 칸을 차지한다(`keepTemps`의 설계). 계산한 인덱스로 원소를 빌리는
    선언을 한 함수에 51개 두면 'Too many local variables'다(전에는 127개, 상수 인덱스는 84개). 루프 몸체는 반복마다
    블록이 끝나므로 쌓이지 않는다.
  - 값을 소유하는 인덱스(맵의 `str` 키)는 담지 않는다(`indexesCanBeHeld`). 읽을 때마다 키를 가져가기 때문이다.
- 테스트 `memory/scope_arg_not_first_shared_write_error`, `scope_arg_not_first_shared_append_error`,
  `alias_scope_computed_index`, `alias_scope_computed_index_panic`, `alias_scope_ref_target_local_panic`,
  `slice_share_local_computed_index`, `slice_share_local_computed_index_panic`,
  `slice_share_local_computed_index_lit_panic`.

## 지역 목록의 루프 · 인자 기록 (2026-12-26, finding N-56)

`project_rc_pairs_across_calls.md`의 "고를 것" 2를 골랐다. 루프 원소의 참조 계수 쌍을 지우려면 먼저 N-56이 루프에서
닫혀야 한다. 이 절은 그 앞부분, 곧 기록과 검사를 넓힌 것이다. 같은 일로 N-56의 남은 꼴도 모두 닫았다.

### 결정

- 값 캡처 루프: `for xs |x|`도 `|&x|`처럼 순회 대상 slice가 보는 원소를 공유로 표시한다(`markLoopSlice`). 전역 · 참조
  경로는 이미 `markLoop`가 표시하므로 그 표시가 없을 때만 더한다. 결정 문서의 `G` 예제는 'Cannot change `G[0]` while a
  call or a loop up the stack borrows `steps`, ...'로 panic한다.
- borrow 인자: 인자 하나가 지역 목록의 원소를 빌리면(`go(&xs[0][0], xs)`) 호출 동안 그 원소 하나를 표시한다
  (`markArgSlices`, 인덱스를 다시 읽을 수 없으면 slice 전체). 같은 호출의 다른 인자 검사(N-218의 `&&` 인자)와 부딪치지
  않도록 인자를 모두 본 뒤에 표시한다.
  - 앞 인자가 코드를 돌리면(`show(&&xs[link(&&ys, xs)], &ys[1][0])`) 뒤 인자의 경로를 앞당겨 읽을 수 없어 표시하지
    않는다. 알려진 한계다.
- `&&` 매개변수 안의 borrow: `row &&[]str`인 함수가 `r := &row.*[0]`을 담으면, `row`가 가리키는 slice 자리 자체를
  표시한다(`borrowedSlot`). 호출자가 가진 다른 사본으로 그 원소(`v[0]`)를 바꾸면 겹친다.
- 호출 · 계산 키 맵이 돌려준 slice에 쓰기(`id(xs)[0] = v`, `m[key][0] = v`): 그 slice를 숨은 지역 변수 `_slice`나 포인터
  `_ref`에 담아 검사한다(`holdWrittenSlice`).
  - 맵 값처럼 자리를 찾아야 하는 경우, 자리를 찾는 시점이 전과 같도록 자리의 키, 쓰는 인덱스, 값을 먼저 계산한다
    (`holdPlaceKeys`, `_index`, `_val`). 처음 구현은 자리를 값보다 먼저 찾아, 값이 맵을 키우면(`m[k][0] = grow(&&m)`)
    포인터가 해제된 메모리를 가리켰다(리뷰).
  - 공유 빌림을 거친 자리(`lookup(h).*[0] = v`, `h &H`)는 담지 않는다. 담으면 포인터로 바뀌어 'Cannot replace a managed
    value through a shared borrow.' 검사가 빠졌다(리뷰).
  - 커밋 뒤 보안 리뷰: 처음에는 `m[k][0] += v`와 deref가 아닌 주소 있는 수신자(`pick(&&h).xs[0] = v`)를 담지 않고 그냥
    지나가 검사가 빠졌다. 이제 수신자를 필드 · 옵션 풀기를 따라 포인터나 borrow까지 내려가 담고, `+=`도 같은 순서(키,
    인덱스, 값, 자리)로 담는다. `op_place` 경로는 미리 계산한 인덱스와 값을 쓴다. 그래도 다시 찾을 수 없는 목록은 컴파일
    오류다.
- 안쪽 블록에서 바깥 지역 변수에 담은 borrow: 그 변수에 숨은 `_hold` 지역 변수를 둔다(`HoldSlot`). 안쪽 블록은 표시를
  묶음으로 `_hold`에 넣고, 다음 대입은 앞 묶음을 끝내고 새 묶음을 넣는다. 묶음은 기존 `AliasHold`처럼 그 변수의 빌림이
  끝날 때 끝난다.
  - `_hold`는 뒤 문장 가운데 블록을 가진 것이 그 변수에 대입할 수 있을 때만 둔다(`laterBlockNames`, 코드 글자로 본다).
    borrow 타입 변수는 통째 대입(`best = v`)만, 구조체는 필드 대입(`w.p = v`)도 센다. 처음에는 이름만 보아
    `struct/particles`의 `p.vx = ...`에도 `_hold`를 두었다.
  - 묶음의 id는 마지막 id에 앞선 표시 수를 윗 바이트로 얹은 것이다(`@borrow_group`, 127개까지). `borrowEnd`는 그 범위를
    모두 지운다.
  - 안쪽 블록 지역 변수의 borrow를 복사하면(`best = r`, 루프 캡처의 `best = x`) 그 표시를 복제한다(`@borrow_dup`,
    `SliceMarks`). `_hold`를 가진 변수를 복사한 변수(`other := best`)도 복제한 표시를 자기 `_hold`에 둔다. 처음에는
    복사본이 `best`의 묶음에 기댔는데, `best`에 다시 대입하면 그 묶음이 끝나 해제된 메모리를 읽었다(리뷰).
  - `_hold`가 없는 바깥 변수에 그런 borrow를 담으면 컴파일 오류다: '`best` would keep a borrow into the elements of a
    list after this block ends, ...'. 코드 글자 판정이 대입을 놓친 경우와 매개변수에 닿는다. 처음에는 오류를 복제나
    묶음이 있을 때만 냈고, 매개변수에 담은 borrow는 블록의 표시로 끝나 해제된 메모리를 읽었다(커밋 뒤 보안 리뷰).
- 쓰기 검사: `@borrow_check`를 명령 `BORROW_CHECK`로 바꿨다. 표시가 하나도 없으면 분기 하나로 지나간다. 표시 스택은
  `ThreadC`로 옮겨(`marks`, `marks_len`, `marks_ex`) VM이 직접 읽는다. 공유 표시(`BORROW_MARK`, `BORROW_MARK_DYN`)는
  독점 표시가 없을 때 검사 없이 넣고, `BORROW_END`는 맨 위 표시를 바로 뺀다.
- 한가한 표시 줄이기(`mir_opt.dropIdleMarks`): 공유 표시는 쓰기 검사와 독점 표시만 본다. 표시부터 끝까지의 모든 경로에
  호출 · drop · 쓰기 검사 · 독점 표시가 없으면(돌아오지 않는 `panic_oob`는 괜찮다) 끝을 지우고, 표시는 기록하지 않는 검사로
  바꾼다(`MarkFlags.check_only`). 인라인된 `xs[i].get()`의 인자 표시가 이 꼴이다.
  - 표시를 넣을 때도 이미 있는 독점 표시와 견주므로(`for xs |&&row|` 안의 `n(&ys[0][0])`) 통째로 지우면 그 panic이
    인라인 여부에 따라 사라졌다(리뷰). 검사 전용 표시는 독점 표시가 없으면 분기 하나로 지나가고, 있으면 기록 없이 견준다.
  - `borrow_mark_dyn`은 다루지 않는다. 플래그가 없고, trait 호출이 끝까지 가는 경로의 호출이라 어차피 남는다.
- 크기 변경: 버퍼를 나눠 쓰는 slice의 제자리 크기 변경(`clear`, `remove`, `<<`)은 먼저 버퍼를 복사하므로(결정 4) 다른
  사본의 원소를 해제하지 않는다. 검사가 필요 없다.

### 남은 것

- `str` 지역 변수 키로 맵 안 slice의 원소를 빌린 것(`t := &m[key][0][0]`)은 맵의 바깥만 표시한다(N-226). 호출이 키를
  숨은 사본으로 가져가 경로를 다시 읽지 못한다.
- 앞 인자가 borrow를 돌려주는 호출이면 뒤의 원소 borrow 인자를 표시하지 않는다(N-227). 표시는 인자보다 먼저 넣는 문장이고
  그런 호출은 숨은 지역 변수로 옮기지 않는다(N-218). 컴파일 오류로 하면 N-218 시험의 맞는 꼴이 막혀 등록만 했다. 앞 인자의
  코드가 인덱스뿐이면 `holdPlaceKeys`로 먼저 계산하고 표시한다(커밋 뒤 보안 리뷰).
- builtin 콜백(`xs.sort(cmp)`)의 원소는 표시하지 않는다.
- 루프 원소의 `retain` · `release` 쌍 지우기("고를 것" 2의 셋째 단계)는 아직이다.

### 비용 (ReleaseSafe, 기준 4a05f37a, 번갈아 11회의 중앙값, ms)

| 벤치 | 전 | 후 | 차이 |
| --- | --- | --- | --- |
| `call/closure` | 4.63 | 4.95 | +7.0% |
| `trait/shapes` | 5.28 | 4.56 | -13.6% |
| `sort/records` | 11.41 | 11.29 | -1.1% |
| `heap/heap` | 4.83 | 4.84 | +0.2% |
| `struct/particles` | 3.33 | 3.38 | +1.5% |
| `json/roundtrip` | 23.10 | 23.16 | +0.3% |
| `text/lines` | 7.95 | 7.90 | -0.6% |
| `map/count` | 20.64 | 20.69 | +0.2% |

| 꼴 (3백만 회) | 전 | 후 |
| --- | --- | --- |
| `xs[i % 4] = s` (관리형 원소 쓰기) | 29.6 | 21.9 |
| `n += xs[i % 4].get()` (인라인된 `&` 원소 수신자) | 10.8 | 15.3 |
| `for xs \|x\|`, 4원소를 백만 번 | 22.7 | 23.7 |

- `call/closure`는 원소 4개짜리 값 캡처 루프를 10만 번 시작한다. 루프마다 표시 하나(명령 6개)가 들어 원소당 몫이 크다.
  원소마다 도는 명령은 그대로다. "고를 것" 2의 셋째 단계(원소의 `retain` · `release` 지우기)가 같은 루프에서 원소마다
  명령 둘을 덜어 낸다.
- 인라인된 `&` 원소 수신자는 표시를 넣고 빼면 18.6이었다. 검사 전용 표시로 줄여 15.3이다. 남은 몫은 주소 계산과 분기다.
- `trait/shapes`가 빨라진 것은 `BORROW_MARK_DYN`의 빠른 경로 덕이다. 원소마다 돌던 Zig 쪽 호출이 크기 조회 하나로
  줄었다.
- 바이트코드가 같아도 배치만으로 10% 안팎이 흔들린다(`struct/particles`에서 13%를 본 적이 있다). 그래서 기준과 번갈아
  쟀다.

- 테스트: `memory/slice_share_loop_value_panic`, `slice_share_loop_global_panic`, `slice_share_arg_by_value_panic`,
  `slice_share_arg_by_value`, `slice_share_ex_param_panic`, `slice_share_call_result_panic`,
  `slice_share_map_key_write_panic`, `slice_share_inner_block_panic`, `slice_share_inner_block_loop_panic`,
  `slice_share_inner_block`, `slice_share_inner_block_copy_panic`, `slice_share_loop_capture_copy_panic`,
  `slice_share_hold_copy_panic`, `slice_share_hold_copy_inner_panic`, `slice_share_hold_copy`,
  `slice_share_map_write_order`, `scope_call_shared_slice_write_error`, `slice_share_ex_loop_inline_arg_panic`, `slice_share_param_hold_error`, `slice_share_field_borrow_write_panic`,
  `slice_share_map_op_assign_panic`, `slice_share_arg_index_code_panic`.

## 값으로 넘긴 `scope` 인자가 든 공유 빌림 (2026-12-28, finding N-225)

전부터 있던 구멍이다. `placeThroughShared`는 빌림을 돌려주는 호출에서 `scope` 인자를 따라가는데(N-190), 인자가 공유
빌림을 든 값이면 거기서 `.none`으로 끝났다. `pw2(1, W{p: h}).xs = v`(`type W: p &H`, `h &H`)가 컴파일되고 같은 주인의
다른 빌림 `s := &h.xs[0]`이 해제된 메모리를 읽었다.

- 결정: 인자가 빌림이 아니면서 빌림을 든 값이면 그 안을 본다(`sema_borrow.walkShared`).
  - 리터럴(`.init`)은 빌림을 든 부분마다 따라가고, 가장 나쁜 결과를 고른다. `.init_case` · `.lift`(옵션 감싸기)는 안의
    값으로 간다.
  - 그 밖의 값(`w := W{p: h}`의 `w`, 필드, 값을 돌려주는 호출 `mk(h)`, 빌린 값 `&&p` · `&p`, `&&W` 매개변수)은
    부분을 볼 수 없으므로 타입으로 정한다(`sharedInType`). 포인터 뒤가 아닌 곳에 공유 빌림이나 span을 들면
    `.borrow` · `.span`이다. 공유 빌림 자체는 전처럼 자리로 따라간다. 타입으로 정하지 못하면 다음 경로를 그대로
    따라간다(값 자체가 공유 빌림 뒤일 수 있다). 자기를 든 타입(`next ?&&L`)은 두 번째 방문에서 멈춘다(`TypeStack`).
  - 내장 `@index_addr`(리스트 · 벡터 · 맵의 `ws[1]`)는 수신자 안의 자리를 돌려주므로 수신자를 타입으로 보지 않는다.
    처음에는 이것을 빼지 않아 `[2]W`의 `ws[1].tag = v`가 오류였다(리뷰).
  - 호출이 배타 빌림(`&&T`)을 돌려주면 그 결과는 공유 빌림에서 나올 수 없으므로, 배타 빌림을 든 부분과 필드만
    본다(`ex_only`). `px(X{a: h, b: k})`(`a &&H`, `b &H`, 결과 `&&H`)는 된다.
- 버린 것: 빌린 값(`peek(&&p)`)은 보지 않고 전처럼 두는 안. 그러면 `scope p &&P`가 `P`에 든 공유 빌림 `p.names`를
  돌려줄 때 같은 구멍이 남는다. 함수가 무엇을 돌려주는지는 호출에서 알 수 없다. 그래서 `P`에 공유 빌림이 있으면 값
  안의 자리를 돌려주는 맞는 프로그램도 오류다(깨지는 변경). 결과를 `&&Tok`으로 돌려주면 `ex_only`로 통과한다. 값으로
  넘긴 `scope` 인자는 자기 안의 자리를 돌려줄 수 없으므로(`scope_return_value_*_error`) 이 오탐이 없다.
- 리뷰와 커밋 보안 점검이 찾은 것: 값을 돌려주는 호출 인자(`pw2(1, mk(h))`)와 `&&W` 매개변수를 그대로 넘긴 인자가
  빠졌고, `ex_only`에서 자기를 든 타입이 깊이 제한에 걸려 오류였다. 모두 고쳤다.
- 테스트 `memory/scope_arg_literal_shared_write_error`, `scope_arg_local_value_shared_write_error`,
  `scope_arg_option_shared_write_error`, `scope_arg_borrowed_value_shared_write_error`,
  `scope_arg_call_value_shared_write_error`, `scope_arg_ex_borrow_holder_shared_write_error`, `scope_arg_literal_ex_write`.

## `op=`의 왼쪽을 시험 분석한 문장 (2026-12-28, finding N-181)

전부터 있던 누수다. `m[k] op= v`의 왼쪽은 두 번 시험 삼아 분석된다. `sema_call.semaOpAssignMethodOn`은 원소에 `op=`
메서드가 있는지 보려고, `sema_assign.holdOperand`는 경로가 자리인지 보려고(`GV[k].n += 1`의 `GV[k]`) 분석하고, 쓰지
않으면 결과를 버린다. 이 분석이 문장을 내지 않는다는 가정은 `Chunk.place_trial`로 몇 곳만 지켰다. 맵의 `hash`가
사용자 함수면 자리를 찾는 동안의 표시(`markMapEntry` → `semaCancelHoist` → `seqFlush`)가 키 사본을 숨은 지역 변수
`_seq`에 담는 문장을 냈고, 그 사본을 가져갈 호출이 버려져 사본이 샜다.

- 결정: 버릴 수 있는 분석은 오버로드 후보처럼 감싼다(`sema_func.Probe`). 쓰지 않으면 `discard`가 그동안 생긴 문장 ·
  지역 변수 · 이동 · 표시 기록을 되돌리고(`undoProbe`), 쓰면 `keep`한다. 문장을 내는 자리마다 `place_trial`을 보게
  하는 안은 버렸다. 메서드가 있으면 시험 분석의 결과를 그대로 쓰므로 그때는 표시와 키가 있어야 하고, 내는 자리가
  여럿이라 빠뜨리기 쉽다.
- 처음 재현(`str` 필드 하나짜리 키)은 12d265af부터 키를 매개변수에 빌려 주어 사본이 없어져 드러나지 않았다. `[]int`
  필드가 있는 키로 재현을 바꿨다.
- 테스트 `memory/map_key_op_assign_hash`.

## 빌림을 거쳐 혼자 가진 버퍼를 해제할 때 (2026-12-28, finding N-221)

전부터 있던 해제 후 읽기다. `ys := xs`, `show(&ys, &&xs[1])`에서 `xs`와 `ys`는 바깥 버퍼를 나눠 가지므로 `p`는
`ys[1]`과 같은 칸을 가리킨다. 함수가 `t := &o.*[1][0].s` 뒤에 `p.* = {}`를 하면 안쪽 버퍼가 해제되고 `t`가 해제된
메모리를 읽었다. 빌림을 거친 쓰기(`p.* = v`)는 빌려 준 쪽이 표시했다고 보고 검사하지 않는다. 호출하는 쪽의 검사(위
N-218 절)는 함수가 `o` 안을 빌릴지 모르므로 그릇 전체(`&ys`)와 원소(`&&xs[1]`)를 견주면 `self.update(&&items[i])`
(`items := self.items`) 같은 흔한 코드가 panic한다.

- 결정: 버퍼가 해제되거나 원소가 옮겨지는 그 순간에 표시와 견준다(`core.cy`의 `check_drop`). 혼자 가진 버퍼일 때만
  해제되므로 `Slice.@deinit`은 `@isUniqueRef`일 때, `move_grow`(자리를 넘는 append), `drop_tail`(`clear` · `pop` ·
  `size_down`), `remove`가 그 원소 범위를 `@borrow_check`한다. 문구는 'Cannot change `the elements of a list` while
  ...'다. 관리되지 않지만 케이스를 담는 원소(`fn` payload의 `enum`)는 해제되지 않아도 `remove`와 `size_down`(`clear` ·
  `pop`) 뒤의 append가 다른 케이스를 쓰므로 그 범위를 'the payload of another case' 문구로 검사한다(`check_reuse`,
  리뷰가 찾음). 함수 안의 지역 변수 `t`는 원소를 표시하므로 첫째 꼴이 잡힌다. 맵의 원소를 `if` 식으로 고른 인자는 호출이
  공유 인자를 표시하므로(`exclusiveLeads`) 함께 잡힌다.
- 다른 값이 버퍼를 함께 가지면 해제되지 않으므로 검사하지 않는다. `snap := l.items`를 돌며 `l.reset()`을 부르는 코드는
  그대로 된다. 컴파일 타임에 `p.* = v`마다 검사를 넣는 안은 버렸다. 공유 여부를 알 수 없어 위 코드가 panic하고, 버퍼를
  해제하는 내장 연산(append · `remove` · `clear`)은 따로 다 찾아야 한다.
- 반복문과 `switch` 캡처가 바깥 slice를 표시할 때(`markOuterSlices`) 참조를 지나면 멈춘다(`behindRef`). `switch
  bs[i].c: case .s |&x|: bs = {}`(`bs []^B`)는 객체를 붙잡고 있어 안전한데, `bs` 버퍼의 표시 때문에 해제 검사가
  panic했다(전체 테스트 `alias_switch_capture_ok`). 호출 인자는 전부터 참조에서 멈췄다(`nextSliceHop`). 지역 변수는
  참조를 지나 빌릴 수 없다('Keep the reference in a local first').
- 평범한 데이터 원소의 빌림(`&o.*[1][0]`, `[][]int`)은 바깥 버퍼만 표시해 안쪽 버퍼의 해제를 잡지 못했다(N-239,
  2027-01-02 닫힘). 칸 자체(`p.*`)를 검사하면 `for xs |&&x|: x.* = {}`처럼 반복문이 표시한 버퍼 안을 쓰는 맞는 코드가
  panic하므로 버렸다. 대신 다른 리스트 원소 안의 평범한 slice를 지역이나 루프가 빌리면 그 slice의 원소를 표시하고
  (`holdPlainElems`, `markLoopSlice`), 평범한 버퍼의 해제 · 이동도 `check_free`로 검사한다. 평범한 원소의 쓰기는
  검사하지 않으므로 이 표시는 해제에만 걸린다. `@isUniqueRef`는 host 호출이라 해제마다 부르면 비싸다. 그래서 what의
  첫 바이트 2로 버퍼 객체를 넘기고, `BORROW_CHECK` opcode가 표시가 있을 때만 들어가는 `borrowCheck2`에서 참조 수와
  원소 범위를 읽는다(새 opcode · intrinsic 없음, 서브에이전트 상의). 200만 번 만들고 늘리는 측정에서 차이가 없었다.
- 비용: `[]T`(관리형 `T`)의 해제마다 표시가 없을 때 끝나는 `@borrow_check` 하나가 는다.
- 테스트 `memory/slice_free_through_borrow`, `slice_free_through_borrow_panic`, `slice_free_if_arg_panic`,
  `slice_grow_through_borrow_panic`, `slice_free_receiver_field_panic`, `slice_remove_through_borrow_panic`,
  `slice_shrink_case_through_borrow_panic`.

## `scope` 호출의 인자 안 옵션 · choice에 든 리스트 (2026-12-28, finding N-174)

전부터 있던 해제 후 읽기다. `scope` 호출의 결과는 인자가 빌려 주는 리스트의 원소를 표시하는데(`collectHeldSlices`),
구조체 필드만 네 겹까지 따라갔다. `rows ?[][]int` 필드에서 `t.fst()`가 `&self.rows.?[0][1]`을 돌려주면, 사본으로
`gr[0] = {}`을 해도 막지 않았다.

- 결정: 옵션의 payload와 choice · result의 케이스마다 payload를 `.?`처럼 따라간다(`payloadPlace`). 값이 그 케이스를
  들고 있는지는 표시할 때에야 알 수 있으므로, 버퍼 범위를 계산할 때(`sliceBufferArgs`) payload를 케이스 검사 없이
  읽고(`uncheckedPath`, payload는 offset 8) 범위에 (태그 == 케이스)를 곱한다(`caseFactor`). 다른 케이스면 범위가 비어
  아무것과도 겹치지 않는다. 케이스를 검사하는 `unwrap_addr`를 그대로 쓰면 `none`인 옵션을 넘긴 맞는 호출이 표시하다가
  panic한다.
- 이 계산은 모든 버퍼 범위에 쓰인다. 프로그램이 쓴 경로(`t.rows.?[0]`)도 전에는 표시할 때 케이스가 다르면 panic했고,
  이제는 빈 범위가 된다. 그 경로는 프로그램이 먼저 읽으므로 거기서 panic한다.
- payload 안의 빌림은 따라가지 않는다. 다른 케이스면 그 자리의 바이트가 수(`C.n(4096)`)나 쓰레기라, 처음에는 그것을
  포인터로 읽어 맞는 프로그램이 segfault했다(리뷰).
- 빈 표시(빈 리스트, 다른 케이스의 payload)는 맵이 항목을 찾는 중이라는 표시(`@mark_map_scan`)가 아니다. 그 표시는
  크기 0으로 알아봤는데, 빈 표시가 있으면 항목 표시가 살아나 `g.m[k].xs.append(size_of_g())`처럼 맞는 코드가
  panic했다. 빈 리스트에서는 전부터 있었고 이번 변경으로 흔해졌다(리뷰). 이제 이름이 없는 크기 0 표시만 그것으로 본다.
- 검사 없이 읽는 것은 첫 payload 뒤로 필드와 payload만 지나는 경로뿐이다(`uncheckedSafe`). 쓰기 검사는 프로그램보다
  먼저 경로를 읽으므로, `g.c.!w.q.rows[0] = {}`(`q ^Q`)처럼 payload 아래에서 포인터나 원소를 읽는 경로를 검사 없이 읽자
  `C.n(4096)`의 수를 주소로 따라가 segfault했다(재리뷰). 그런 경로는 전처럼 케이스를 검사한다.
- 깊이 제한을 4에서 16으로 올렸다. 값은 자기를 담을 수 없고 빌림은 옵션 뒤에서 멈추므로(`?&T`는 관리형이 아니다) 깊이는
  선언의 깊이다.
- 남은 것(N-240): 벡터(`rows [2][][]int`)와 맵 안의 리스트, payload에 든 빌림 너머의 리스트. 벡터는 원소마다 `@index_addr` 호출을 만들어야 하고, 맵은
  값의 수를 컴파일 때 모른다.
- 테스트 `memory/scope_slice_in_option`, `scope_slice_in_option_panic`, `scope_slice_in_choice_panic`,
  `scope_slice_nested_struct_panic`, `scope_slice_case_borrow`, `map_scan_empty_mark`,
  `write_check_case_payload_pointer_panic`.
- 리뷰가 찾은 전부터 있던 것: 결과를 바로 인자로 넘기거나 전역 참조를 인자로 준 `scope` 호출은 표시하지 않는다(N-241).

## 빌림을 담은 리터럴을 바로 `switch`하거나 돌 때 (2026-12-28, finding N-175)

전부터 있던 해제 후 읽기다. `switch` 제어식과 반복문은 자리(`markLoop`), `scope` 호출(`markScopeCalls`), 분기 식
(`markLoopBranches`)만 따라가고, 리터럴의 인자는 보지 않았다. `switch V.r(&h.xs[0]):`의 케이스나
`for HP{s: h.xs.span()}.s |x|:`의 본문이 다른 참조로 `gh.xs = {}`를 해도 막지 않았다.

- 결정: 제어식이나 반복 대상이 필드, payload, 내장 그릇의 원소 · span 호출을 거쳐 리터럴(`init` · `init_case` ·
  `lift`, 옵션 변환, 주소를 얻으려고 숨은 지역 변수에 둔 리터럴)을 읽으면(`literalRoot`), 리터럴이 담은 값마다
  (`literalLeaves`) 지역 변수가 그 리터럴을 담을 때와 같은 자리를 표시한다(`markLiteralBorrows`).
  - 빌림(`&h.xs[0]`)은 평가 전에 표시한다. 참조 뒤의 자리와 전역의 자리는 `markLoopPlaces`로, 리스트 원소는 바깥
    리스트의 버퍼로 표시한다.
  - `scope` 호출은 반복 대상과 같이 `markScopeCalls`로 평가 전과 후에 표시한다. 프로그램의 코드를 돌리는 호출은 문장이
    도는 동안 받는 쪽을 스스로 표시하므로 다시 표시하지 않는다. 처음에는 평가 전에 표시해서, 배타 `scope` 호출
    (`X.r(h.*.firstm())`)이 그 표시와 부딪혀 맞는 프로그램이 panic했다(리뷰).
  - `switch`에서는 빌리는 케이스만 표시한다(mark sink).
  - 커밋 뒤 자동 보안 리뷰가 찾은 세 꼴도 막았다. 전역의 리스트를 받는 내장 호출(`HP{s: G.xs.span()}`)은 그 전역을
    표시한다(`markLoopGlobalCall`). 반복문의 전역 표시는 첫 전역만 보므로, 둘째 전역도 이렇게 표시된다. 리터럴 안
    리터럴에서 읽은 값(`V.r(W{p: &h.xs[0]}.p)`)과 그 span(`V.s(HP{s: h.xs.span()}.s[0..])`)도 따라간다. 분기 값과 나란히 놓인 값(`Q{a: if (c) &k else &j,
    b: &rs[0][1]}`)도 표시한다. 전에는 분기 값이 있으면 분기가 빌린 것만 표시했다.
- 바뀐 것: 리터럴이 호출이나 인덱스로 읽은 참조 뒤의 자리를 빌리면(`switch V.r(&nxt(h).xs[0]):`) 지역 변수에 담을 때와
  같이 컴파일 오류가 난다.
- 리터럴 안의 trait 객체 메서드 호출(`S{s: d.items()}`)은 호출이 문장 끝까지 객체를 표시하므로(`markTraitReceiver`)
  건너뛴다. `collectPlaces`가 그런 받는 쪽을 오류로 보고하지 않도록 `alias_return`을 잠시 `.plain`으로 둔다.
- 테스트 `memory/literal_borrow_ok`, `switch_literal_borrow_panic`, `switch_literal_slice_elem_panic`,
  `loop_literal_borrow_panic`, `loop_literal_vector_borrow_panic`, `switch_literal_global_elem_panic`,
  `loop_literal_span_panic`, `switch_literal_global_span_panic`, `loop_literal_two_globals_panic`,
  `switch_literal_nested_panic`, `switch_literal_beside_branch_panic`,
  `switch_literal_inner_span_panic`, `loop_literal_inner_span_panic`.

## `str` 지역 변수 키의 맵 안 리스트 원소 (2026-12-28, finding N-226)

전부터 있던 해제 후 읽기다. `holdSliceBuffers`는 문장 뒤에 경로(`m[key][0]`)를 다시 읽어 버퍼를 표시하는데,
`slicePath`가 관리형 인덱스 지역 변수를 모두 거부했다. 호출이 관리형 키를 가져가면(`_seq`) 첫 읽기가 키를 해제하므로
두 번째 읽기가 해제된 키를 쓰기 때문이다.

- 결정: 부르는 쪽이 빌려 주는 키(`lentByCaller`: `str`, 빌려 주는 필드만 가진 구조체)는 지역 변수에 그대로 남으므로
  받아들인다. 맵이 프로그램의 `hash`나 `==`를 불러 항목을 찾는 키(`mapEntryRunsScript`)는 다시 읽으면 그 코드가 다시
  돌므로 전처럼 거부한다. 표시 범위는 문장 직후에 한 번 계산하므로, 그 뒤에 키를 바꿔도(`key = 'b'`) 표시는 옛 항목에
  남는다.
- 분기 안의 빌림(`if (m.contains(key)) &m[key][0][0] else &d[0][0]`)은 표시하지 않는다. 표시는 어느 분기가 돌았든 경로를
  다시 읽으므로(N-220), 키가 없는 쪽에서 'The map does not have this key.'로 맞는 프로그램이 panic했다(리뷰). 정수 키는
  전부터 그렇게 panic하며 N-220에 남는다(`lentKeyPath`).
- 같은 문장에서 키를 바꾸는 꼴(`t, key = &m[key][0][0], 'b'`)은 정수 키처럼 컴파일 오류가 된다.
- 남은 것(N-242): 지역 변수가 아닌 `str` 키(호출 `&m[k()][0][0]`, 필드 `&m[h.k][0][0]`, 전역, `key.*`).
- 테스트 `memory/map_str_key_elem`, `map_str_key_elem_panic`, `map_str_key_loop_panic`, `map_str_key_scope_panic`,
  `map_str_field_key_panic`, `map_str_key_branch`.
