# 전역 · `^` 뒤 자리의 빌림을 실행 시간에 검사한다 (2026-12-04)

상태: 결정(사용자, 2026-12-04, "실행 시간 배타성 검사"). 구현됨(2026-12-04, `src/sema_alias.zig`).

아래 절은 날짜순 기록이고, 각 절의 '남은 것'은 그날의 상태다. 지금 열린 구멍은 등록부 `docs/study/10-findings-register.md`의
'빌림의 열린 구멍' 절에서 관리한다. 안전 쪽 오탐은 "마감 판정" 절에 있다.

## 구멍

전역이나 참조(`^T`) 뒤의 자리를 빌려 넘기면, 부른 쪽 코드가 다른 이름(전역, 같은 객체를 가리키는 다른 `^`)으로 그 값을
바꿔 빌림이 해제된 메모리를 가리킨다. 빌림 검사기는 지역만 센다(`project_borrow_model.md` R6 "`^T` 참조 뒤의 값은 세지
않는다"). 전역의 `&&` 수신자만 꺼내 두기(`sema_move.takeGlobal`)로 막혀 있었다.

```cy
global g ^H = ^H{xs={'a', 'b'}}
fn bump():
    g.xs = {}
h := g
for h.xs |x|:      -- `h.xs`를 빌린 채
    bump()         -- 다른 이름 `g`로 `xs`를 바꾼다
    print(x)       -- 해제된 원소
```

같은 꼴: `f(&g)`에서 `f`가 `g = {}`, `print(h.m)`에서 원소의 `text()`가 `g.m[k] = v`(재해시), `h.show()`(`&` 수신자)
안에서 전역 별칭으로 필드 교체. Data Structures 리뷰가 `print`의 `#[view]`로 찾았고(`project_print_view.md`), `&`로는 원래
닿았다.

## 비교

- Swift(SE-0176 "Enforce Exclusive Access to Memory", Swift 5): 지역 · 값 타입은 정적으로, 전역 · 클래스 속성 · 탈출 클로저
  캡처는 동적으로 검사한다. 접근(read · modify)의 시작과 끝을 런타임 표에 적고, 겹치는 접근 가운데 하나라도 modify면
  'Simultaneous accesses to 0x..., but modification requires exclusive access'로 멈춘다. read끼리는 된다. 최적화가 접근이
  지역에 머문다고 증명하면 표를 건너뛴다.
- Rust: `static mut`은 `unsafe`, 공유 소유(`Rc<T>`)에서 바꾸려면 `RefCell<T>`이고 `borrow()` · `borrow_mut()`이 런타임
  계수로 겹침을 막는다('already borrowed: BorrowMutError' panic). 빌림이 끝나면 계수가 내려간다(guard의 `Drop`).
- Python · Go: 참조 의미와 GC라 해제된 메모리는 없다. 순회 중 바꾸면 Python은 dict만 'dictionary changed size during
  iteration'(런타임 검사), Go는 정의되지 않은 순서.
- Zig: 검사 없음(안전 모드에서도 별칭 변경은 잡지 않는다).

Cyber의 `^T`는 Swift 클래스, 전역은 Swift 전역과 같은 자리다. Rust식 `RefCell`은 타입을 바꿔야 해서 기존 코드를 모두
고친다. Swift식이 표면을 바꾸지 않는다.

## 결정

1. 빌림 표: 스레드마다 `(주소, 크기, id)` 목록. 지역만 거치는 코드는 표를 건드리지 않는다.
2. 표에 적는 자리(빌림): 전역 안이거나 `^` · 포인터를 거쳐 닿는 자리(`placeReachedByAlias`)를
   - 호출 인자로 빌려 넘길 때(`&`, `&&`, `#[view]`, 수신자). 스크립트 코드를 부르지 않는 builtin 호출은 뺀다.
   - `for`가 순회하는 동안.
   적는 것은 그 자리의 가장 바깥 그릇(`h.m[k]`면 `h.m`)이다. 맵 · 리스트의 원소는 그릇이 커지거나 줄면 옮겨진다. 숨은 지역
   `BorrowMark`가 표의 줄을 갖고, 소멸자가 지운다. 그래서 `return` · `break` · 오류 · 취소에서도 지워진다. 마지막 `^`
   대상은 숨은 지역이 붙잡아(retain) 그 `^`를 다른 값으로 바꿔도 객체가 살아 있다.
3. 검사하는 자리(쓰기): 전역 안이거나 `^` 뒤의 관리형 값을 바꾸거나 옮기는 곳. 대입(`g = v`, `h.m = v`, `h.m[k] = v`),
   `&&` 수신자의 꺼내 두기(`g.append(v)`, `h.xs.append(v)`). 표가 비어 있으면 바로 지나간다. 겹치면 panic:
   'Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory, because the borrow would point to
   freed memory. ...'.
4. 단위는 주소 범위다. `h.a`를 빌린 채 `h.b`를 바꾸는 것은 된다(Swift의 속성 단위와 같다).

## 버린 안

- 정적 오류(전역 · `^` 자리를 스크립트를 부르는 호출에 빌려 넘기면 오류): 메서드 수신자(`node.find(k)`)와 `for`까지 막아야
  닫히는데, 그러면 `^` 객체의 메서드를 거의 못 부른다.
- `print` · `#[view]`만 정적 오류: `#[view]`가 연 길만 닫고 `&` · `for` · 수신자는 남는다. 사용자가 고를 우회도 없다
  (`^` 필드는 옮길 수 없다).

## 구현

- 표: `Thread.borrow_marks`, `builtins/core.zig`의 `@borrow_push` · `@borrow_pop` · `@borrow_check`. 숨은 지역의 타입은
  `core.cy` 끝의 `BorrowMark_`(소멸자가 pop). core.cy 끝에 둔 것은 테스트가 core의 줄 번호를 적어 두기 때문이다.
- 표에 적는 자리(`sema_alias.anchorOf`): 잎에서 뿌리로 걸으며 리스트 · 맵 원소(`@index_addr(&c, k).*`)를 만나면 그릇
  `c`로 바꾸고, 포인터를 지나면(필드의 수신자가 포인터, 포인터의 `deref`) 거기서 멈춘다. 뿌리가 전역 · 캡처면 그 자리다.
  지역에서 끝나면(포인터를 지나지 않음) 검사하지 않고, 빌림을 지나면 빌려준 쪽이 이미 적었다고 보고 건너뛴다.
- 마지막 포인터가 지역이 아니면 숨은 `_ref` 지역에 한 번 계산해(`^T`는 복사해 붙잡음) 자리를 다시 읽을 수 있게 한다.
- 호출: `matchFuncSig` · `matchGenericFuncRt`가 인자를 맞춘 뒤 `markCallArgs`. 부를 함수는 `Chunk.match_callee`로 받는다
  (함수 값이면 null). 스크립트 코드를 부르지 않는 builtin(템플릿 인스턴스가 아니고 함수 값 · trait 인자도 없음)이면 공유
  빌림은 적지 않고 `&&`는 쓰기로 검사한다(`h.xs.append(v)`). 호출식을 만든 곳(`endCallMarks`)이 결과를 숨은 지역으로
  옮긴 뒤 표시를 지워 `g.xs = plus(&g.xs)`가 된다. 빌림을 돌려주는 호출은 문장 끝까지 둔다.
- 포인터를 빌림으로 넘긴 인자(`h.walk()`의 `&H` 수신자, `^T`나 `*T`를 `&T` 매개변수에)는 매개변수 타입으로 알아보고
  그 대상 전체(`h.*`)를 적는다. 그래서 `&` 메서드 안에서 다른 이름으로 같은 객체의 관리형 필드를 바꾸면 panic한다.
- 호출의 표시는 인자 배열을 열쇠로 `Chunk.call_marks`에 쌓는다. 호출을 분석하는 사이 다른 호출이 분석될 수 있어(취소
  pad의 소멸자) 목록을 비우지 않고 열쇠로 찾는다. 맞췄지만 만들지 않은 호출의 표시는 문장 끝까지 간다.
- `for`: `_iterable` 앞에 블록 수명의 표시. `^T`를 도는 `for l |x|`는 `_iterable` 뒤에 그 대상.
- 쓰기: 필드 대입 · 전역 대입 · `@index_addr` 대입 · `p.* = v`의 관리형 값, 전역의 꺼내 두기(`takeGlobal`).
- 비용: `^` 빌림이 몰린 micro bench(`n.sum()` · `G.sum()` · `n.xs = ...` 3백만 번)에서 ReleaseFast 약 9%.

## 남은 구멍

- (2026-12-13 고침, N-43 세션 1 절의 '조건 오탐') 빌림을 돌려주는 호출의 표시는 문장 끝까지 간다. `if first(&g.xs).* == 1: g.xs = {}`처럼 조건식에 있으면 본문의
  대입이 panic한다(안전한 쪽의 오탐, Fable 리뷰 2026-12-04). 값을 지역에 먼저 읽으면 된다.
- (2026-12-09 아래 "지역에 담은 빌림"에서 고침) 지역에 담은 빌림(`r := &h.xs`)과 `scope` 함수가 돌려준 빌림은 그 문장
  동안만 적혔다(findings N-1).
- 스크립트 코드를 부르지 않는다고 본 builtin 메서드도 원소 타입의 `@deinit`이나 사용자 `hash` · `==`를 부를 수 있다
  (`sema_move.mayRunScript`와 같은 가정).
- 멈춘 generator · fiber가 가진 표시도 문구는 "a call or a loop up the stack"이다. 판정은 맞다.

## 지역에 담은 빌림 (2026-12-09, findings N-1)

사용자 결정(2026-12-09, "1안으로 진행해"): 지역에 담은 빌림의 표시를 마지막 사용까지 둔다. 정적 거절(`^` 뒤 자리의
빌림을 지역에 담지 못하게)은 버렸다. 너무 많은 코드를 막는다.

구멍: `a := ^Array[int]{...}; b := a; r := &a.*[0]` 뒤 `b.* << i`를 되풀이하면 `r.*`가 해제된 버퍼를 읽었다(종료 0,
쓰레기 값). 원소가 `str`이면 호스트 abort(06장 `17_alias_direct.cy`). 전역 자리의 빌림을 지역에 담는 것은 이미 정적
오류였다('`&G[0]` borrows into a list or a map that a global holds, ...').

- 기록: 문장이 빌림을 지역에 담으면(선언, 지역 대입, 필드 대입 `addFieldBorrowLoan`, 다중 대입의 `_multi`, `scope` 인자를
  `&&` 매개변수에 넣는 호출) `Chunk.alias_pending`에 대상 지역 · 정적 주인 · init IR을 적는다. `semaStmt`가 끝날 때
  (`sema_alias.endStmtHolds`) init IR에서 빌린 자리를 모은다: `&p`, `scope` 호출의 수신자, 구조체 리터럴 · `init_case` ·
  `lift`의 안. 자리의 anchor(`anchorOf`와 같은 규칙)를 찾아 경로를 복제하고, 문장 뒤 같은 블록에 숨은 `_ref` · `_mark`
  지역을 선언한다(`BorrowMark_`, `@borrow_push`의 `local=true`). 경로는 필드 · `.*` · `.?`(`unwrap_nz`) · 살아 있는 지역만
  가질 수 있어 다시 읽어도 같은 자리다. 마지막 참조를 `_ref`로 복사해 붙잡는 것은 호출 표시와 같다.
- 끝: 정적 검사가 그 빌림을 세는 주인 지역(`parent_local`)을 열쇠로 한다(`AliasHold`). 문장마다 비어휘적 수명 처리
  (`sema_stmt.endBorrowsAfter`) 뒤에 `endFreeHolds`가, 현재 블록의 표시 가운데 주인을 빌린 지역(`active_borrows` ·
  `active_ex_borrows` · `borrow_loans`)이 없어진 것을 소멸시킨다. 그래서 복사(`r2 := r`) · 컨테이너(`W{p=r}`) · 대여도
  정적 계수가 덮는다. 아니면 블록 끝의 지역 정리가 지운다.
- 바깥 블록의 지역이 안쪽 블록에서 그런 빌림을 받으면(`if c: r = &a.*[1]`, `out = r`, `w.p = &a.*[0]`) 표시가 먼저 끝나므로
  컴파일 오류(`checkHoldOutlives`). 경로를 다시 읽을 수 없으면(`&hs[0].xs[0]`) 컴파일 오류.
- 문구: 'Cannot change `b.*` while a local borrows `a.*[0]`, which shares its memory, because the borrow would point
  to freed memory. Change it after the last use of that local.' 배타 빌림 겹침은 'Cannot borrow `x` exclusively while a local
  borrows ...'.
- 함께 고친 정적 구멍: zero union 옵션(`?^H`)의 `.?`(`semaUnwrapOption`)이 결과에 주인을 적지 않아 `g := &h.next.?.xs[0]`
  뒤 `h.next = none`이 통과했다. 다른 갈래처럼 `parent_local`을 잇는다.
- 비용: 표시는 anchor가 포인터를 지날 때만 생긴다. 지역만 거치는 코드는 그대로다.
- 확인: 저장소의 `.cy` 1463개를 변경 전 · 후 CLI로 컴파일해 첫 오류 줄을 비교했다(달라진 것은 새 오류 테스트 셋).
  테스트 `memory/alias_local_borrow.cy`(되는 꼴), `alias_local_borrow_panic` · `alias_local_container_panic` ·
  `alias_local_scope_panic` · `alias_local_multi_panic` · `alias_local_outer_error` · `alias_local_index_error` ·
  `borrow_unwrap_ref_error`.
- Fable 리뷰(2026-12-09) 반영:
  - 호출 인자가 `holdPointer`로 숨은 `_ref`에 옮긴 포인터(`first(&self.h.xs)`)를 문장 뒤에 읽던 오탐: 옮긴 자리를
    `Chunk.alias_ptr_subst`에 적고, 경로를 다시 읽을 때 원래 식을 읽는다. 포인터가 아닌 옵션의 언랩(`unwrap_addr`)도 복제한다.
  - 바깥 블록 검사가 주인만 비교해 바깥 블록의 표시에서 온 빌림(`r = w.p`)도 거절하던 오탐: 표시마다 그것을 가진 지역
    (`Chunk.alias_holders`, 복사한 지역은 원본의 표시를 이어받음)을 적고, 이 문장이 만든 표시와 출처 지역의 표시만 본다.
  - `if` 식 · `switch` 식 · `?else`가 주는 빌림: 값이 숨은 지역에서 읽혀 자리가 보이지 않으면, 그 문장이 쓴 포인터 뒤
    자리의 빌림(`&p`, `Chunk.alias_created`)을 모두 표시한다.
  - 람다가 캡처한 `^T`를 거친 빌림은 정적 주인이 없다: 그 빌림을 가진 지역(holder)의 비어휘적 끝(`borrow_ended`)까지
    표시한다(holder가 없으면 블록 끝).
  - 같은 문장의 뒤쪽 호출 · 대입이 표시 전에 자리를 바꾸는 꼴(`r, k := &h.xs[0], grow(h2)`, `r, h2.xs = &h.xs[0], {}`):
    빌림(`CreatedBorrow`)을 만든 뒤 같은 함수에서 스크립트를 부를 수 있는 호출이나 `checkWrite`(builtin `&&` 호출 ·
    대입)가 오면 `later`를 켜고, 지역에 담기면 컴파일 오류. 그 빌림을 인자로 받는 호출은 그동안 표시하므로 끈다. 호출
    인자의 자리는 원래 다른 인자 뒤에 계산한다(F-260). `scope`가 아닌 매개변수에 넘긴 빌림(`arg_only`)은 `if` 식의
    대체 표시에서 뺀다. 람다 본문의 빌림은 함수 깊이(`proc`)로 거른다.
  - 2차 Fable 리뷰(같은 날)가 찾은 것: 다중 대입의 다른 쌍의 대입, 문장 안 람다 본문의 빌림을 바깥 문장이 집어 VM
    크래시, 넘기기만 한 인자 빌림의 표시, 캡처 빌림이 블록 끝까지 가던 오탐. 모두 위 규칙으로 고쳤다. `^Node` 커서
    루프(`cur = &cur.next.?.*`)는 바깥 블록 규칙에 걸린다: `var cur ^Node`로 쓴다(문구에 안내).
  - `if` · `while` 머리의 호출이 빌림을 지역에 넣는 꼴(`if set(&&w, &a.*[0]):`)은 표시가 본문 뒤에 생겨 컴파일 오류.
  - 다중 대입의 `_multi`를 거친 빌림은 받는 지역이 `_multi`가 받은 식에서 자리와 출처를 찾는다. 한 문장의 같은 빌림은 한
    번만 표시한다(`&&`이면 스스로와 겹친다).
  - 실패한 오버로드 후보가 남긴 기록은 후보를 버릴 때 지운다.
  - 정적 구멍(기존): 안쪽 블록에서 바깥 빌림 지역을 다시 대입하면(`if c: r = &x`) 옛 주인의 계수가 풀렸다. 옛 주인을
    대여로 남긴다(`sema_borrow.heldOwners` · `addLoans`).
- 남은 것: 표시는 문장 단위로 끝난다(비어휘적 수명과 같은 단위).
- `hr := &h; r := &hr.xs[0]`의 컴파일러 panic(findings N-10, 2026-12-09 고침): 참조가 두 겹 이상인 값의 멤버 접근 ·
  필드 대입 · 메서드 호출은 한 겹 남을 때까지 `.*`를 넣는다(`sema_expr.derefToOneRef`, 사용자 결정: 컴파일 오류 대신
  Rust식 자동 풀기). 명시적 `hr.*.xs[0]`과 같은 IR이라 빌림 검사 · 실행 시간 표시도 같다. 메서드는 원래 타입에서 먼저
  찾고 없을 때만 푼다.

## `scope` 함수가 돌려준 빌림 (2026-12-09, findings N-11 · N-12)

사용자 결정(2026-12-09, "혼합: 호출자 표시 + callee 오류"): 호출자는 `scope` 인자가 가리키는 `^` 하나까지 표시하고,
`scope` 함수는 그보다 깊은 `^` 너머 자리를 돌려주지 못한다. 대안이던 "callee 오류만"(`&^T` 매개변수도 막음)과
"호출자 표시만"(구조체 필드의 `^`, 두 번째 `^`가 구멍으로 남음)은 버렸다.

- 구멍: 호출자는 `scope` 호출이 빌린 자리를 `&p`의 `p`로만 알았다(`scopeReceiver`). `h.first()`(`h ^H`)는 인자가 포인터
  값이라 자리를 놓쳤고(N-11), `first(&h)`(`scope hr &^H`)는 자리 `h`가 지역이라 표시가 없는데 callee가 `hr.*` 너머를
  돌려줬다(N-12).
- 호출자: `scopeReceiver`가 `^T` 값 인자는 `h.*`를, `&p`의 `p`가 `^T`이면 `p`와 함께 `p.*`(`target`)를 준다. 지역에 담은
  빌림(`collectPlaces`)과 호출 인자로 넘긴 `scope` 결과(`markCallArgs`) 모두. 다시 읽을 수 있는 경로(`plainPath`)만.
- callee: `checkReturnOwners` 끝의 `checkReturnHops`가 돌려주는 값의 자리 경로에서 `^`를 지나는 곳을 찾는다
  (`deepRef` · `deepPlace`). `scope` 매개변수 자체 또는 그 대상(`hr.*`)이 아니면 컴파일 오류. 안쪽 `scope` 호출은 그 인자
  자리와, 매개변수가 `&^T`이면 그 `^`까지 본다. 지역은 N-1 표시를 만들 때 같은 검사로 `AliasHold.deep`을 적고, 돌려주는
  지역(복사 포함, `alias_holders`)의 표시를 본다. 호출 표시가 숨은 `_ref`로 옮긴 포인터는 `alias_ptr_subst`로 원래 식을 본다.
- 막히는 꼴: 연결 구조를 따라간 빌림 반환(`&self.head.?.next.?.val`), `^` 필드를 거친 메서드 결과(`w.h.first()`). `^Node`를
  돌려주고 호출자에서 빌린다.
- `if` · `switch` 식 · `?else`가 문장의 지역(`_temp`)에서 주는 빌림은 그 문장이 쓴 `^` 뒤 자리의 빌림(`alias_created`,
  `deepCreated`)을 모두 본다. 갈래 안의 `scope` 호출 결과(`if c: hr.next.?.first() else ...`)는 보지 못한다(남은 구멍).
- 기존 동작: `return hr.*`(`-> scope &H`)는 'Cannot tell which value the returned borrow points into.' 오류.
- Fable 리뷰(2026-12-09) 반영: 구조체에 담은 `^T` 복사(`It{w=self, cur=self.h}`)는 빌림이 아니다(`deepRef`의 `lent`).
  `scope` 매개변수를 복사한 빌림 지역(`hr2 := hr`, 표시 없음)은 매개변수처럼 본다. 따라갈 깊이(16)를 넘으면 오류.
  빌림 매개변수에 넘긴 `scope` 호출 결과(`take(first(&h), h)`)도 그 호출의 자리와 target을 표시한다. 남은 꼴은 findings
  N-16(callee 쪽 지역 필드 · 옵션 · 바인딩, 호출자 쪽 `&^H` 값 인자 · 중첩 호출 · 원소 · trait · `if` 식). 흐름을 보지 않아
  `r := &hr.next.?.xs[0]` 뒤 `r = &hr.xs[0]; return r`도 거절된다(2026-12-13 N-42에서 고침).
- `concurrency/fiber_await.cy`의 "wait_any 목록이 fiber가 멈춘 사이 사라져도 됨" 사례는 `box.span()`의 수신자가 이제
  표시되어 panic한다(명시 `box.*.span()`은 전부터 panic). `fiber_await_list_change_panic.cy`로 옮겼다.

## `scope` 호출이 돌려준 빌림의 남은 꼴 (2026-12-09, findings N-16 호출자 쪽)

사용자: "N-16 호출자 쪽". N-11 · N-12 리뷰가 남긴 호출자 쪽 구멍을 같은 방식(자리를 다시 읽을 수 있으면 표시, 못 읽으면
컴파일 오류)으로 막았다.

- `scopeReceiver`: 빌림 인자의 자식이 `^T`이면(`first(p)`, `p := &h` 또는 매개변수 `hr &^H`) `place`는 없고(빌려준 쪽이
  표시) `target`이 `arg.*.*`다. `plainPath`는 지역 · 상수 인덱스의 원소(`@index_addr(&hs, 0).*`)도 받는다. 표시할 때
  `holdPointer`가 `^`를 숨은 `_ref`에 한 번 읽어 담으므로 인덱스는 한 번 더 평가된다(지역 · 상수라 부작용 없음). 지역이
  담으면 `holdPlace`가 경로를 문장 뒤에 다시 읽어야 해서 원소는 기존 규칙대로 오류.
- `^`가 호출 결과면(`first(href(&w))`) `unheld`. 표시가 필요한 곳(지역이 담음, 실행 코드를 부를 수 있는 호출의 인자)만
  `reportUnheldRef` 오류. `print(first(href(&w)).*)`처럼 표시가 필요 없으면 통과.
- `if` · `switch` 식 · `?else` 갈래 값인 `scope` 호출은 `sema_borrow.joinBranchOwner`에서 `noteBranchValue`가
  `alias_created`에 적는다. `keptPlaces`의 대체 경로와 callee의 `deepCreated`가 본다. 처음엔 모든 `scope` 호출을
  `endCallMarks`에서 적었으나, 지역 대입이 빌림이 아닌 값에도 `keepLocalBorrow`를 불러(`sum += log.*[i]`) 원소 읽기의
  호출을 대체 경로가 집어 거짓 오류가 났다. 컴파일러가 만든 raw 포인터를 거친 자리(`n?.name_ref()`의 `_chain`)는
  지역 자리라 적지 않는다(`refAnchored`).
- 캡처: `semaCaptureUnwrap`이 빌림 캡처에 `holdCapture`를 불러 본문 앞에서 바로 표시한다(`holdPending`, 머리의
  `alias_created`는 처음부터 본다). 주인 없는 hold라 캡처가 사는 동안, 즉 본문 끝까지 간다. 비어휘적 수명은 문장이 선언한
  지역만 끝내고 캡처는 끝내지 않는다. 정적 검사도 같다(`if (?&str(&xs[0])) |r|: print(r); xs = {}`는 컴파일 오류).
  `for`의 원소 캡처(`elem_of`)는 루프 표시가 맡아 제외.
- 곁에 막힌 callee 쪽: 갈래 안 `scope` 호출(i19 · a4), `if o |v|` 바인딩(i12).
- 남은 꼴(findings N-16): trait 객체 수신자(`d.fst()`, `call_trait`는 `scope` 정보가 없고 대상 크기를 정적으로 모름),
  callee 쪽 지역 구조체 필드 `b.p`(i2 · i15), 옵션 지역 `o.?`(i11), `for ... |&x|` 바인딩(i17).
- 저장소 `.cy` 1472개 컴파일 결과 바뀜 0.
- Fable 리뷰(2026-12-09) 반영: 캡처 hold와 `deepCreated`가 둘러싼 문장 머리의 `alias_created`까지 보아 유효한 코드를
  거부하던 것(안쪽 `if (...) |q|`의 대체 경로, `if` 본문의 `return r`). `semaStmt`가 가장 안쪽 문장의 시작점을
  `Chunk.alias_stmt_created`에 두고 둘 다 거기서부터 본다. `plainPath`가 모든 `deref(call)`을 인덱스로 보아 사용자 함수
  (`&href(&w).*`)를 두 번 평가하던 것: builtin 타입의 `@index_addr`만 받는다(`builtinIndex`), 그 밖은 `unheld`.
- 리뷰가 찾은 남은 꼴(findings N-16): 같은 문장 뒤쪽 호출(`r, k := first_of(&h), grow(h2)`, 갈래 값도)은
  `checkNoLaterCall`이 `scope` 호출을 모른다(기존). 캡처나 지역 빌림을 바깥 `?&T` 지역에 담으면(`out = r`) hold 밖으로
  샌다(기존, `&T` 지역은 오류). 상수 아닌 인덱스 식(`first_of(&hs[i+1])`)은 호출 인자여도 오류인데 `hs[i+1].first()`는
  통과한다(인자 `&p`를 숨은 지역에 한 번 담으면 풀린다).


### 같은 문장 뒤쪽 호출 · 바깥 `?&T` 지역 (2026-12-09, findings N-16 이어서)

사용자: HANDOFF "다음 제안" 이어서. 위 절이 남긴 두 건전성 구멍과 리뷰가 찾은 같은 갈래를 막았다.

- 뒤쪽 호출: `checkNoLaterCall`은 `alias_created`의 `&p`만 알아 `r, k := first_of(&h), grow(h2)`를 놓쳤다. `endCallMarks`가
  `^` 뒤 자리를 빌리는 `scope` 호출을 `CreatedBorrow{call_only}`로 적는다(`noteScopeCall`, 조건은 `noteBranchValue`와 같다).
  자리 노드는 `ScopeReceiver.node`(`place_node`)라 `collectPlaces`가 낸 자리와 맞는다. `call_only`는 `later`에만 쓰고
  대체 경로(`keptPlaces`, `deepCreated`)는 보지 않는다(처음 시도의 `sum += log.*[i]` 오탐을 피함).
- 인자 순서: `scope` 호출 결과는 그 호출 때 만들어지고 뒤 인자가 그 뒤에 돈다(`&p` 인자 자체는 F-260대로 다른 인자 뒤에
  계산). `noteCallOfCreated`가 인자마다 `laterIn`으로 그 안의 빌림 기록을 찾아 `later`면 컴파일 오류: `scope` 호출,
  갈래 값(`noteBranchResult`), 인자가 만드는 값 안의 `&p`(`P{p=&h.xs[0]}`). 구조체 리터럴 · 옵션 · 필드 · `.*` · `.?`,
  주소를 얻으려 옮긴 숨은 지역(`(if (c) opt_of(&h) else none).?`)의 초기값까지 따라간다. 빌림을 담지 않는 값
  (`xs.insert(xs[0], bump())`의 `xs[0]`)은 이미 읽었으니 보지 않고, `&p` 인자의 경로는 그 안의 호출만 본다(전역을 take한
  숨은 지역은 값 자체). callee가 builtin이어도 받은 빌림을 읽으므로 같다.
- 바깥 `?&T` 지역: `checkHoldOutlives`가 출처 지역을 `sourceLocal` 하나로 찾아 `?&T`의 `.init`(옵션 생성) · 구조체
  리터럴에 든 지역을 못 봤다. `sourceLocals`가 `.init` 인자까지 내려간다. 캡처를 담는 `w = W{p=r}`도 같다. 갈래 값
  (`out = if (c) r else r`)은 숨은 지역에서 읽혀, 문장의 갈래가 준 출처 지역(`Chunk.alias_branch_srcs`, `joinBranchOwner`가
  적음)을 모두 본다.
- 갈래 격리(기존 오탐): 한 갈래의 스크립트 호출이 다른 갈래의 빌림에 `later`를 켜 `r := if (c) &h.xs[0] else
  first_of(&h)`가 오류였다(HEAD에서도). `if` 식 else, `?else` · `!else` 기본값, `switch` case마다 앞 갈래들의 `later`를
  저장했다 되돌린다(`saveSiblingLater` · `restoreSiblingLater`). `if`는 조건 뒤부터 센다. `?else` · `!else`는 옵션 식
  시작부터 세되, 옵션 식이 빌림을 지역에 담았으면(`set(&&b, &h.xs[0]) ?else grow(h2)`) 기본값이 그 뒤에 돌므로 옵션 식
  끝부터 센다(`siblingStart`, 리뷰가 찾은 회귀). 끝나지 않는 else 블록(`?else:`, `!else |e|:`)은 문장을 떠나므로 문장
  시작(`alias_stmt_created`)부터 되돌린다.
- 갈래 값 인자: `take(if (c) first_of(&h) else ..., grow(h2))`는 인자가 숨은 `_temp` 지역이고, 갈래 안 `&p`는 F-260의
  늦은 계산을 받지 못해 같은 구멍이었다. 분기 식이 끝날 때 결과 읽기를 `call_only` · `branch_result`로 적는다
  (`noteBranchResult`). `branch_result`는 `checkNoLaterCall`의 AND에서 뺀다: 갈래 안에서 켜진 `later`를 늦게 만든
  기록이 지우던 회귀(`w := if (c) P{p=&h.xs[0], k=grow(h2)} else ...`). `!else |e|:` 블록(`semaUnwrapResElse`)은 결과 식
  시작을 몰라 빠졌다(남은 꼴).
- 보수적인 것(기존 `&p` 규칙과 같음): 뒤쪽 인자 · 같은 문장 뒤쪽 호출이 스크립트 함수면 빌린 자리를 바꾸지 않아도
  오류다. `cmp(first_of(&h), first_of(&h2))`, `take(first_of(&h), pure(1))`도 거절된다(HEAD에서는 통과, 깨지는 변경).
  자리를 바꾸는지는 정적으로 알 수 없다(전역 · `^`를 통해 바꿀 수 있다). 지역에 먼저 담는다. 사용자 승인(2026-12-09,
  "추천대로 승인").
- 남은 꼴: `r := ident(if (c) &h.xs[0] else first_of(&h))`는 `ident`가 갈래 안 기록에 `later`를 켜 오탐(기존).
  `alias_branch_srcs`는 문장 단위라 조건 안 갈래 값도 출처로 잡는다: `out = if (take(if (c) r else r, 1) > 0) &x else
  &x`(안쪽 블록 `r`)는 오탐 오류(HEAD는 통과). 갈래 식마다 구간을 잡으면 정밀해진다.
- 2차 Fable 리뷰 반영: `&p` 인자 경로 안 갈래 값(`&(if (c) first_of(&h) else ...).*`)은 `branch_result`만 노드로 대조,
  `noteBranchValue`가 `alias_branch_srcs`에 자기 항목을 `appendSlice`하던 것(재할당 시 해제된 버퍼 읽기, 중첩마다 두 배)은
  출처를 적을 때 숨은 지역 대체를 타지 않게(`sourceLocals2`의 `branches`).
- 테스트: `alias_scope_later_call_error` · `alias_scope_later_arg_error` · `alias_branch_later_arg_error` ·
  `alias_struct_later_arg_error` · `alias_local_outer_option_error` · `alias_local_outer_capture_error` ·
  `alias_local_outer_branch_error` · `alias_else_kept_later_error`, `alias_scope_ref_ok`에 되는 꼴(앞선 호출, 값 읽은 뒤
  호출, 같은 블록 `?&T`, 갈래 격리). Fable 리뷰 재현 70개는 panic 없음.

## 참조 옵션의 payload 빌림 (2026-12-09, findings N-13 · N-17)

사용자: "N-13 진행해". `nx := &n.next.?`(`next ?^N`, zero union 옵션)가 'TODO: unwrap_nz'이던 것.

- 코드 생성: `bc_gen.genAddressOf2`의 `unwrap_nz` 갈래가 옵션 자리의 주소를 구하고, 그 값을 읽어 `unwrap_nz`로 none을
  검사한 뒤 주소를 준다(zero union은 payload가 옵션 자신). 문구는 `n.next.?`와 같다.
- 실행 시간 표시: `anchorOf` · `findAnchor`가 `unwrap_nz`에서 멈춰 `&n.next.?`에 표시가 없었다. 그러면 `h2.next = none`
  뒤 `nx.v`가 null을 읽어 segfault. `.?`를 지나 옵션 자리(`n.next`)를 anchor로 삼는다. `&n.next.?.xs[0]`처럼 `.?` 너머
  `^`를 지나는 경로는 전처럼 그 `^`를 복사해 붙잡는다.
- 곁에 찾은 구멍(findings N-17, 기존): `^M` 값을 `&M` 매개변수로 넘기면 sema가 `bitcast`로 바꿔, `markCallArgs`(호출
  동안)와 `scopeReceiver`(결과를 지역이 담은 동안)가 포인터 인자로 보지 못했다. 둘 다 `bitcast` 안의 `^`를 본다.
- Fable 리뷰 반영:
  - 전역 옵션의 payload(`r := &G.?`, `&GW.o.?`)는 `findAnchor`가 전역에서 null이라 표시가 없어 `G = none` 뒤 segfault.
    전역 자리 빌림은 자리가 남아 안전하지만 `.?`를 지난 빌림은 아니다: `.?`를 지나 전역에 닿으면 anchor를 준다.
  - 소유하지 않는 값의 옵션(`?fn() -> int`)은 대입이 `checkWrite`를 부르지 않아 `&m.cb.?` 뒤 `h2.cb = none`이 VM null
    크래시. zero union 옵션은 managed가 아니어도 필드 · 전역 · `p.* =` 대입에서 검사한다(`sema_assign.checkUnmanagedWrite`,
    오른쪽을 숨은 지역에 먼저 담음).
  - N-17의 남은 꼴: 변환을 지역 · 필드에 담으면(`var r &M = m`, `W{p=m}`) `collectPlaces`가 `bitcast`를 몰랐다. 안의 `^`
    대상을 자리로 준다.
  - `refAnchored`에 `unwrap_nz` 갈래(일관성).
  - 남긴 기존 구멍(findings N-18): 빌림을 감싼 값을 값 매개변수로 넘기면(`usew(W{p=&m.*})`, `usem(&m.*)` for `n ?&M`)
    호출 동안 표시가 없다(`markCallArgs`의 값 매개변수 갈래는 `scopeReceiver`만 본다).
- 테스트: `borrow_unwrap_ref_addr`, `borrow_unwrap_ref_addr_none_panic`, `alias_unwrap_ref_addr_panic`,
  `alias_unwrap_global_panic`, `alias_unwrap_fn_option_panic`, `alias_ref_conv_arg_panic`, `alias_ref_conv_local_panic`,
  `alias_scope_ref_conv_panic`. 저장소 `.cy` 컴파일 결과 바뀜은 새 테스트뿐.

## 값 인자에 감싼 빌림 (2026-12-10, findings N-18)

- 문제: `markCallArgs`의 값 매개변수 갈래가 `scope` 호출 결과만 표시해, 구조체 리터럴(`usew(W{p=&m.*})`), 그 안의 `^`
  변환(`W{p=m}`), 옵션 매개변수(`n ?&M`에 `&m.*`)로 넘긴 빌림은 호출 동안 표시가 없었다. 호출 안에서 전역으로 그 자리를
  바꾸면 해제된 `str`을 읽었다.
- 결정: `sema_alias.wrappedPlaces`가 값 인자의 `.init` · `init_case` · `lift`를 평가 순서대로 걸어 `&p`, 빌림으로의 `^`
  변환, `scope` 호출의 자리를 모으고, 호출 동안 표시한다(`call_marks`). 실행 코드를 부를 수 없는 호출이면 건너뛴다.
- 표시는 마지막 `^`를 숨은 지역에 먼저 읽는다(`holdPointer`). 값 안에서 그보다 앞선 부분이 호출이면(`W2{k=swap(),
  p=&h.m.*}`) 읽는 순서가 바뀐다: 결과가 달라지거나(`&p`) 표시와 인자가 다른 객체를 본다(변환). 이 꼴은 컴파일 오류
  '`h.m.*` borrows a place behind a reference, but an earlier call in the same argument could change that reference. ...'. 지역 `^`(`&m.*`)는 숨은 지역이 필요 없어 괜찮다.
- 변환의 `^`가 호출 결과면(`W{p=getg()}`) 그 `^`를 숨은 지역에 담고 인자가 그것을 읽는다(전에는 `plainPath`가 아니면
  조용히 버림).
- 갈래 식 값을 인자로 넘기면(`usew(if (c) W{p=&m.*} else ...)`, `usem(if (c) &m.* else &m.*)`) 어느 갈래가 돌았는지 몰라
  표시할 수 없다. 갈래가 `^` 너머 자리를 빌렸으면 컴파일 오류 'An argument borrows `m.*` behind a reference through an
  `if` or `switch` expression, `?else` or `!else`. ...'. 지역에 먼저 담으면 지역 표시(`keptPlaces`)가 맡는다.
  버린 안: 모든 갈래의 자리를 호출 전에 다시 읽어 표시. 돌지 않은 갈래의 `.?` · 인덱스가 panic할 수 있다.
- `collectPlaces`의 `bitcast`는 빌림 타입으로의 변환만 본다: `as[Ptr[M]] m`은 raw 포인터라 검사하지 않는다(리뷰 3).
- Fable 리뷰 반영: 위 앞선 호출 · 호출 결과 변환 · 갈래 식 · raw 포인터, `script` 확인을 자리 모으기 앞으로. 남긴 것은
  findings N-19(임시 값 필드 인자, 호출 결과 `^` 변환 누수, `pick(W{...})` · 구조체 뒤 인자 오탐).
- 테스트: `alias_wrapped_arg_panic`, `alias_wrapped_conv_arg_panic`, `alias_option_arg_panic`, `alias_wrapped_arg_ok`,
  `alias_wrapped_after_call_error`, `alias_branch_arg_error`, `alias_wrapped_conv_call_panic`. 저장소 `.cy` 컴파일
  결과 바뀜은 새 테스트뿐.

## 임시 값 필드 인자와 호출 결과 `^` 변환 (2026-12-10, findings N-19)

- 임시 값 필드: `usem(W{p=&m.*}.p)`처럼 구조체 리터럴에서 읽은 필드를 넘기면 빌림 갈래(`address_of` · 포인터 · `scope`
  호출)에 걸리지 않아 표시가 없었다. `sema_alias.tempFieldSlot`이 필드 읽기를 따라 리터럴의 그 필드 값 자리로 가고,
  `wrappedPlaces`가 그 값만 걷는다(다른 필드의 빌림은 표시하지 않는다). 앞 필드가 실행 코드를 부를 수 있으면
  `after_call`(N-18의 규칙).
- 메모리를 가진 리터럴은 `semaManage`가 숨은 `_temp` 지역에 먼저 담는다. 필드는 그 지역의 초기값(`declare_local.init`)을
  따라간다(`hiddenLocalDecl`). 거기서 `holdPointer`가 필요한 자리(`&h.m.*`, `W{p=h.m}`)는 컴파일 오류: 숨은 지역은
  표시보다 먼저 선언되어 그 초기값이 뒤에 선언되는 `_ref`를 읽을 수 없고, 표시가 경로를 다시 읽으면 사이의 문장이
  참조를 바꿀 수 있다. 지역 `^`(`&m.*`)는 괜찮다.
- 호출 결과 `^` 변환: `sema_lit`의 `^T` → `&T` 암묵 변환이 소유한 값(호출 결과)을 `bitcast`로 덮어 놓지 않았다(누수).
  이제 `semaManage`로 문장 동안 숨은 지역에 담고 빌림의 부모를 그 지역으로 한다. `&getg().*`와 같은 꼴이라, 지역에 담으면
  'Cannot assign to local ... shorter lifetime.'이다. 인자 자리는 그대로 된다.
- 오탐: `noteCallOfCreated`가 인자 자체가 `&p` · 호출 · 지역일 때만 `later`를 지워, 구조체 리터럴 · 옵션 · 임시 값 필드
  안의 빌림은 그 호출이 표시하는데도 `later`로 남았다(`r := pick(W{p=&m.*})`). `clearWrapped`가 `wrappedPlaces`가 걷는
  부분을 같이 지운다.
- 오탐이 아니라고 본 것: `usex(X{p=&&m.*}, rd(W{p=&m.*}))`의 뒤 인자 오류. 리터럴 안 빌림은 리터럴을 만들 때 잡히고 그
  뒤에 `rd`가 돈다(N-16 규칙). 최상위 `exm(&&m.*, rd(...))`가 되는 것은 `&p`를 다른 인자 뒤에 잡기 때문(F-260).
- 빌림 필드 너머 읽기: `semaField`가 수신자가 빌림 · 포인터면 결과를 주소 있는 자리로 본다. 전에는 임시 수신자
  (`W{p=&m.*}.p`) 너머 `.xs`가 주소 없는 값이 되어 `semaEnsureAddressable`이 retain 없이 숨은 지역에 복사하고 문장 끝에
  놓았다(원본 해제). 리터럴의 빌림 필드를 읽으면 리터럴을 문장 동안의 숨은 지역에 담아, 그 너머를 지역에 담으면
  'shorter lifetime' 오류다(`r := &W{p=&m.*}.p.xs[0]`, N-1 표시가 리터럴 안을 따라가지 못한다). 그래서 `rdm(W{p=&G.*}.p)`
  같은 비지역 `^` 경로는 위 `reportWrappedInLocal` 오류가 된다.
- Fable 리뷰 반영: 숨은 지역 안 builtin `scope` 호출(`VS{sp=h.m.xs.span(), ...}.sp`)이 `holdPointer`로 선언 전 지역을
  읽던 컴파일러 panic, 숨은 매개변수(`$self`)의 선언 없음, 위 빌림 필드 너머 읽기. 남긴 기존 구멍은 findings N-20.
- 테스트: `alias_wrapped_field_arg_panic`, `alias_wrapped_field_local_panic`, `alias_wrapped_field_error`,
  `alias_wrapped_field_after_call_error`, `alias_ref_conv_call_ok`, `alias_ref_conv_call_local_error`.

## 리터럴 너머 빌림의 남은 꼴과 `scope` 호출 중 참조 교체 (2026-12-10, findings N-20)

- 리터럴 너머: N-19의 `tempFieldSlot`(필드 읽기만)을 `tempSlot`으로 넓혔다. 값 자리에서 필드 · 상수 인덱스(`[1]W{..}[0]`,
  `@index_addr`) · 옵션 풀기(`deref(unwrap_addr)`, `unwrap_nz`) · 숨은 지역 초기값을 따라 리터럴의 그 부분으로 간다.
  `lentTempSlot`은 `&p` 자리와 빌림 매개변수 값에서 리터럴 안의 자리(`&W{..}` 수신자는 리터럴 전체)나 리터럴이 든 빌림을
  지나는 자리(`&W{p=&m.*}.p.xs`는 `&m.*`)를 찾는다. 상수가 아닌 인덱스는 인덱스 부분에서 멈추고 컨테이너(리터럴 전체)로
  올라가 모든 원소를 표시한다(덜 정밀하지만 안전).
- `scope` 메서드를 값으로 거친 꼴(`VS{..}.sp[..]`)은 `scopeValueBase`로 끝 인자를 찾아 `wrappedPlaces`에 넘긴다.
- 갈래 값의 필드(`(if (c) W{..} else W{..}).p`)는 경로의 뿌리 지역(`rootLocal`)에 `checkBranchArg`를 건다.
- `scope` 호출 중 참조 교체: 호출 동안 `_ref`가 옛 대상을 잡아 호출 안에서는 안전하지만, 문장 끝에 `_ref`를 놓으면
  돌려준 빌림이 해제된 옛 대상을 가리키고, `keptPlaces`는 경로를 다시 읽어 새 대상을 표시했다. 고른 안: `scope`
  매개변수의 인자는 마지막 홉의 참조 자체(`h.m`, `G`, `lastHopRef`)도 호출 동안 표시한다(`markArg`). callee가 그 참조를
  바꾸면 panic. 결과를 지역에 담지 않는 꼴(`idswap(&h.m.*).xs.len()`)도 panic이라 보수적이다. 대안(돌려준 빌림이 사는
  동안 `_ref`를 늘림)은 숨은 지역 수명을 문장 뒤로 옮기는 일이라 미뤘다.
- Fable 리뷰 반영: 바깥 참조 교체(`&h2.h.m.*`에서 `GH2.h = ...`, `&GH.m.*`에서 `GH = ...`)는 가는 길의 참조를 모두
  표시(`markArg`가 `lastHopRef`를 되풀이). 함수 값 호출은 callee가 없어 `scope` 인자를 몰랐다: `markCallArgs`가
  시그니처의 `scope_param_idx`를 받는다. 상수가 아닌 인덱스의 값 매개변수 · `&p` 꼴(`usew([2]W{..}[k])`,
  `uses(&[2]W{..}[k].p.xs)`)은 `wrappedPlaces` · `lentTempSlot`이 `tempSlot` 실패 때 리터럴 전체로 올라간다. 변환한
  옵션(`?&M(&m.*)`)은 builtin `@init` 호출과 옵션 리터럴 `{tag, payload}`를 따라간다. 갈래 값 수신자는 숨은 지역이 갈래
  결과 지역을 복사해 `rootLocal`이 그 복사를 따라간다. `clearWrapped`는 고른 부분이 아니라 리터럴 전체(`tempRoot`)의
  `later`를 지운다(`t += rdm(W3{p=&m.*, q=&m.*}.p)` 오탐). 참조 표시 문구는 참조 이름(`h.m`)을 쓴다.
- 남긴 것: 참조 표시는 공유 표시라, 그 참조를 든 객체를 callee가 배타로 빌리면(`GC.*.touch()`) panic한다(기존 배타 규칙과
  같은 꼴, 문서화). 없애려면 위 대안(`_ref` 수명 연장)이 필요하다.
- 테스트: `alias_lit_unwrap_panic`, `alias_lit_receiver_panic`, `alias_lit_lent_place_panic`, `alias_lit_index_panic`,
  `alias_lit_scope_span_panic`, `alias_lit_branch_field_error`, `alias_scope_ref_swap_panic`,
  `alias_scope_ref_swap_wrapped_panic`, `alias_lit_conv_option_panic`, `alias_lit_index_value_panic`,
  `alias_lit_branch_receiver_error`, `alias_scope_ref_outer_panic`, `alias_scope_ref_func_value_panic`, `alias_lit_ok`.

## `scope` 빌림의 마지막 꼴 (2026-12-13, findings N-16 남은 것)

사용자: "N-16 잔여". 앞 절들이 남긴 callee 쪽 세 꼴, trait 객체 수신자, `!else |e|:` 블록 결과 인자를 막았다.

- callee 지역: `deepRef`가 지역 값 경로를 따라간다. `.field`(수신자가 포인터 · 빌림이 아닌 값), `.unwrap_nz`,
  `.deref(.unwrap_addr(.address_of(x)))`(`o.?`)에서 바탕 지역까지 내려가 그 지역이 `AliasHold.deep` 표시의 holder인지 본다
  (`isDeepLocal`). `b := B{p=&hr.next.?.xs[0]}; return b.p`, `b.p = ...` 대입, `o := hr.next.?.opt(); return o.?`.
- `for` 캡처: 빌림 순회의 캡처는 hold를 만들지 않아(루프 표시가 맡음) holder가 아니다. `for` 문이 반복 대상이
  `deepIterable`(`scope` 매개변수 너머가 아닌 `^` 뒤 자리)이면 캡처를 `Chunk.alias_deep_locals`에 적는다(`noteDeepCapture`,
  본문 클로저가 이름으로 찾음). 그 지역의 복사(`y := x`)는 `checkHoldOutlives`가 이어 적는다. 블록이 끝나면 `dropHolds`가 뺀다.
- trait 객체: `call_trait`는 `scope` 정보도 대상 타입도 없어 표시할 수 없다. 빌림(`borrow_only`)을 돌려주는 `call_trait`를
  `scopeReceiver`가 `unheld`(`trait`)로 내, 표시가 필요한 곳(지역이 담음, 실행 코드를 부를 수 있는 호출의 인자)에서
  `reportUnheldRef`가 trait 문구로 오류. 같은 식 안의 사용(`print(d.fst().*)`)은 그대로. 대안(실행 시간에 객체 크기를 읽어
  표시)은 VM 쪽 크기 조회가 필요해 미뤘다.
- `!else |e|:` 블록: `.unwrap_res_or_block`이 결과 식 앞의 `alias_created` 길이를 잡고 `semaUnwrapResElse` 뒤
  `noteBranchResult`를 부른다(`?else:` 블록과 같음). `for`의 `else |err|:`는 인자 자리가 아니라 빼었다.
- Fable 리뷰(2026-12-13) 반영: trait 메서드의 `scope`가 수신자가 아닌 인자면(`d.sel(&s)`) 그 인자를 표시한다
  (`CallTrait.scope_idx`, trait 선언의 암묵 수신자는 `cy.NullU8`). `&d.fst().*`를 담는 것도 trait 오류(`traitCallUnder`).
  문구를 "지역이나 대상을 바꿀 수 있는 호출이 담을 수 없다"로(`print(d.fst())`처럼 인자로 넘긴 경우도 맞게), 갈래 값 인자
  문구에 `!else`.
- 리뷰가 찾은 남은 구멍은 모두 이 변경 전부터다(findings N-42 · N-43). callee 쪽은 `deepRef`가 꼴별 대조라 지역 흐름(갈래 값,
  `?else` 기본값, 빌림의 빌림, `?&T(x)` 변환, 다중 대입, 벡터 원소)을 다 따라가지 못한다. 근본 해법 후보는 빌림 검사기의
  loan · owner 전파(`borrow_loans`, `borrow_pending`, `borrow_via`)에 "다른 `^`를 지남" 비트를 얹어 `checkReturnOwners`가 보는
  것. 빌림 검사기가 이미 모든 흐름을 따라가므로 꼴을 하나씩 더할 필요가 없다. 사용자 결정 대기.
- 남은 꼴(오탐, 안전 쪽): `ident(if (c) &h.xs[0] else first_of(&h))`, 조건 안 갈래 값의 `alias_branch_srcs` 과포함. 재대입한
  깊은 지역(`y = &hr.xs[0]; return y`)은 2026-12-13 N-42에서 고쳤다.
- 테스트: `scope_return_deep_field_error`, `scope_return_deep_option_error`, `scope_return_deep_for_error`,
  `alias_trait_scope_error`, `alias_res_else_later_arg_error`, `scope_return_ref`에 되는 꼴.

## 호출 결과 span의 원소와 옵션 변환 (2026-12-13, findings N-43 일부)

- 원인: `&hh.items()[0]`는 `@index_addr(&_temp, 0).*`가 된다. span을 주소로 넘기려 `sema_move.semaEnsureAddressable`
  (관리 값이면 `semaManage`)가 호출 결과를 식 수명의 `_temp`에 담고, 문장 끝 `collectPlaces` 때는 그 지역이 이미 스택에
  없어 원래 호출을 볼 수 없었다.
- 고침: 두 함수가 `scope` 호출(`borrow_only` 결과의 `.call` · `.call_trait`)을 담을 때 (`_temp`를 읽는 IR 식, 호출)을
  `Chunk.alias_temp_src`에 적는다. 문장 단위로 `StmtMark` · `resetStmt`가 비운다(겹쳐 싣기 후보를 버릴 때도). IR 식은
  포인터 동일성으로 찾는다. `collectPlaces`의 `.address_of`가 자리를 따라 내려가 그런 지역을 만나면(`tempCallUnder`) 그
  호출의 자리를 모은다. 구체 타입은 수신자 `hh`를, trait 객체는 기존 trait 컴파일 오류를 낸다.
- `?&str(x)`는 `Option.@init(scope x Self)` 호출이고 인자는 옵션 `.init` 리터럴이다. `collectPlaces`는 builtin `@init`의
  옵션 리터럴 인자를 통째로 보고(`&span[i]`, 구조체 리터럴 안의 빌림도), `scopeReceiver`는 `.lift` · `.init_case`를 벗기고
  옵션 `.init`의 인자를 본다(호출 인자 · `sourceLocal` 경로).
- 리뷰(Fable)가 찾은 남은 꼴(이번 변경 전부터): trait span `for`, 갈래 값 안의 `&hh.items()[0]`(갈래 문장이 끝나며
  `alias_temp_src`가 비워지는 것으로 추정), `scope &T` 결과의 자리(`&hh.fst().*`, 구체 타입), span 원소에서 다시 부른
  `scope` 호출(`hh.elems()[0].tags.span()`, `scopeReceiver`가 `_temp`를 보지 않음), 값 타입 전역(`&G.items()[0]`). 같은
  `_temp`가 컴파일 타임 빌림 검사도 지나간다(findings N-45, `^T` 없이 `r := &xs.span()[0]; xs = {...}`).
- 새로 거절: 인덱스에 호출이 있는 원소 빌림(`&hh.items()[hh.items().len() - 1]`)과 다중 선언은 기존 "later call" 규칙.
- 기존 오탐(이번과 무관, 다음 절에서 고침): `while hh.items().len() < 4: h2.xs = ...`는 조건의 `scope` 호출 표시가 본문 동안 남아 panic.
- 테스트: `alias_scope_span_elem(_panic)`, `alias_scope_option_conv_panic`, `alias_scope_option_elem_panic`,
  `alias_scope_option_struct_panic`, `alias_trait_span_elem_error`, `alias_trait_option_conv_error`.

## `scope` 호출을 거친 빌림의 남은 꼴과 조건 오탐 (2026-12-13, findings N-43 세션 1)

- 갈래 값: `if (c) &hh.items()[0] else ...`의 `&_temp[0]`은 `findAnchor`가 `_temp` 지역에서 멈춰 `noteBorrowExpr`가
  기록하지 않았고, 갈래 결과 숨은 지역을 담는 지역은 `keptPlaces`가 `alias_created`에서만 자리를 찾는다. 고침:
  `callBehindRef`(자리가 참조 뒤를 빌리는 `scope` 호출을 지나면 기록). 전역 `G`는 앵커가 아니므로(`findAnchor`) 세지 않는다.
  처음 판은 `refAnchored`로 전역도 세어 `show(if (c) &G.items()[0] else ...)`를 거절했다(Fable 리뷰).
- 경로 안의 구체 `scope` 호출(`&hh.fst().*`, `&hh.efst().name`): `tempCallUnder`가 `alias_temp_src`의 `_temp`뿐 아니라
  경로의 `.call`도 본다. builtin `@index_addr`는 컨테이너로 내려가고, `scope` 매개변수가 있는 `borrow_only` 결과의 호출이면
  그 호출을 돌려준다. `collectPlaces`는 `scope` 호출 수신자 자리 아래의 호출도 되짚는다(`hh.elems()[0].tags.span()`).
- 값 타입 전역: `borrowsIntoGlobalBuffer`가 `_temp`(`sema_alias.tempCallOf`), `Span.@index_addr`(`isSpanIndex`), 옵션 변환
  (`isOptionInit`), `.lift` · `.init_case` · 옵션 · 구조체 리터럴을 따라간다. 한계(64걸음 · 깊이 8)를 넘으면 빌린 것으로 본다.
- 전역 리스트를 빌린 갈래 값(`r := if (c) &G.xs[0] else &d`, `o ?else &G.xs[0]`, 이번 변경 전부터의 구멍):
  `noteBranchValue`가 `Chunk.alias_global_branch`에 (노드, `alias_created` 길이)를 적고, 그 갈래 식의 `noteBranchResult`가
  자기 갈래의 항목을 거둬 결과 숨은 지역의 선언을 `global_take_res`에 올린다. 그래서 감싼 꼴(`?&str(if ...)`, `&(if ...).*`,
  `W{p=if ...}`)도 같은 규칙에 걸리고, 조건 안에서만 쓰인 안쪽 `if`는 바깥 결과로 새지 않는다. 첫 판은 문장 단위 플래그라
  `r := if ((if (c) &G.xs[1] else &G.xs[0]).len() > 3) &a else &b`를 거절했다(Fable 리뷰). `borrowsIntoGlobalBuffer`의
  `.local` 갈래는 죽은 지역도 IR id로 찾는다(`declOfIrLocal`, 읽힌 갈래 결과 지역은 `.dead`).
- 조건 오탐: 빌림을 돌려주는 호출의 표시는 문장 끝까지 남는데(`endCallMarks`), `if` · `while`(`else if` 포함)의 문장 끝은
  본문 뒤다. 고침: `sema_stmt.semaCondExpr`가 조건 값을 숨은 `_cond` 지역에 담고 조건이 만든 숨은 지역을 바로 소멸 · 빌림
  해제한다. 부수 효과: 조건 임시 값의 `@deinit`이 본문 전에 돈다. unwrap 캡처 조건(`if e |v|`)은 그대로.
- 리뷰가 찾은 이번 변경 전부터의 구멍: N-47(unwrap 캡처 · 호출 인자 갈래 값의 전역 빌림), N-48(갈래 값 span의 원소 · `for`).
  그대로 둔 오탐: `show(if (true) G.fst() else G.fst())`('An argument borrows `G` behind a reference ...', `noteScopeValue`의
  `refAnchored`), 마지막 사용 판정이 문자열 글자 안 이름을 세는 것(N-44의 남은 꼴, `&hh.fst().*`도 이제 표시되어 드러남).
- 테스트: `alias_scope_{branch_elem,else_elem,switch_elem,call_deref,call_field,elem_span}_panic`, `alias_scope_branch_cond`,
  `global_{scope_span_elem,scope_option_conv,branch_buffer,else_buffer,struct_lit_buffer}_error`.

## 전역 리스트를 빌린 캡처 · 인자와 갈래 값 span (2026-12-13, findings N-47 · N-48, 마감 계획 세션 2)

- unwrap 캡처: `sema_stmt.semaCaptureUnwrap`이 `borrow_only` 페이로드의 옵션을 `borrowsIntoGlobalBuffer`로 보고 지역 바인딩과
  같은 오류를 낸다. 사본 페이로드(`if G.m.get(k) |v|`)와 `for`의 원소 캡처(`elem_of`)는 보지 않는다.
- 호출 인자: 비갈래 `take(&G.xs[0])`은 `markCallArgs`가 `G.xs`를 표시하지만, 숨은 지역에서 읽는 값(갈래 결과, 전역을 잡은 호출의
  `_res`)은 표시할 자리가 없다. `sema_borrow.borrowsIntoGlobalBufferByLocal`(전역 자체에서 출발한 경로는 빼고 `global_take_res`
  지역으로 끝나는 경로만)이 참이면 스크립트를 돌리는 호출의 인자는 컴파일 오류. 세션 1이 받아들였던
  `show(if (c) &G.items()[0] else ...)`도 같은 구멍이라 거절한다(`show`가 `G.xs = {}`를 하면 해제된 메모리). 리뷰 중 드러난
  `take(G.get_or_put(k, v))`(callee가 `M = {}`)도 같은 규칙으로 닫았다.
- 갈래 값 span의 원소: `keptPlaces`가 앵커 없는 자리(갈래 결과 숨은 지역의 `[0]`)를 먼저 버리고, 남은 것이 없으면 문장의 갈래
  항목(`alias_created`)으로 되돌아간다. 전에는 버리기 전에 판정해 되돌아가지 않았다.
- 갈래 값 span의 순회: `sema_alias.markLoopBranches`가 `for` 머리에서 iterable 앞의 `alias_created` 항목(갈래가 빌린 자리)을
  모아 루프 동안 표시한다. 전역은 앵커가 아니므로(`findAnchor`) 필드 경로의 전역(`fieldsOfGlobal`)을 표시해 비갈래
  `for G.items()`(`markLoop`)와 같은 panic을 낸다.
- 테스트: `global_capture_buffer_error`, `global_capture_branch_buffer_error`, `global_branch_arg_buffer_error`,
  `global_take_res_arg_error`, `alias_branch_span_elem_panic`, `alias_branch_span_loop_panic`, `alias_global_branch_loop_panic`.
- 리뷰(Fable)가 찾은 같은 계열의 남은 꼴과 고침:
  - N-49 루프: `markLoopBranches`가 iterable이 갈래 결과 지역 자체일 때만 봤다. `readsBranchResult`가 필드 · deref · unwrap ·
    리터럴 · 호출 수신자(`[0..]`, `.span()`, `.?`, `[0].tags`)와 `_temp` 사본을 따라 갈래 결과 지역을 찾는다. 전역 자리는
    필드 경로만 보던 것을 원소까지(`globalOfPlace`) 넓혀 뿌리 전역 전체를 표시한다. `for` 머리의 전역 버퍼 규칙
    (`sema_borrow.globalBufferRoot`): 경로가 전역에서 출발하면(`for M['a'].span()`) 뿌리 전역을 표시하고, 숨은 지역을 거치면
    (`for M.get_or_put(k, {})`) 갈래 iterable이 아닌 한 컴파일 오류.
  - N-50: 갈래 결과를 다시 담은 `_temp`를 `noteTempSrc`가 기록하고(`alias_temp_src`의 `orig`가 `.local`) `tempCallUnder` ·
    `borrowsIntoGlobalBuffer`가 따라간다. 전역 자리 자체를 빌린 갈래 결과(`if (c) &G.xs else ...`)는 `GlobalBranch.place`로
    적어 `Chunk.global_place_res`에 올리고, 그 너머로 호출(원소 · `span`)을 거치면 전역 버퍼 빌림으로 본다.
  - N-51: `keptPlaces` · `holdPlace`의 앵커를 `keptAnchor`로. 메모리를 관리하는 전역 자리 자체(`gg := &G`, `xs := &G.xs`)도
    지역이 사는 동안 표시한다. 전역 자리의 빌림은 그 자체로는 매달리지 않지만 지역을 거친 원소 빌림이 버퍼를 가리킨다.
    전역을 대입하는 것만이 아니라 같은 전역의 필드를 대입해도 지역이 살아 있으면 panic(안전 쪽, 마지막 사용 뒤에는 된다).
  - 남은 꼴: `take(&(if (c) ?[&]str(G.xs.span()) else none).?[0])`(옵션 갈래의 `.?`, 세션 3의 N-53에서 고침), 구조체 리터럴
    갈래의 필드 iterable `for (if (c) Wp{s=hh.items()} else ...).s`(`f15`). 오탐(안전 쪽): 갈래 안에서 길이만 읽은 안쪽 갈래도
    표시(`m05` · `m06`), `w := W{p=&loc[(if ...).len()]}`(`h14`), `get_or_put` 결과에 프로그램 메서드 호출(`d04`).
- 테스트(리뷰 반영): `global_branch_span_elem_error`, `global_branch_place_arg_error`, `global_take_res_loop_error`,
  `alias_branch_span_path_loop_panic`, `alias_global_map_span_loop_panic`, `alias_global_local_borrow_panic`.
- 재리뷰(Fable)와 자동 보안 리뷰 반영:
  - `globalBufferRoot`의 `root`는 참을 돌려주는 경로에서만 적는다(`.init`의 앞 인자가 거짓이어도 `G`를 남겨 `M`을 표시하지 않던
    `W2{a=&G.xs, s=M.get_or_put(...).span()}.s`).
  - 갈래 iterable의 한 갈래가 숨은 지역(`get_or_put` 결과, 그런 안쪽 갈래)으로 전역 버퍼를 빌리면 표시할 수 없어 오류
    (`GlobalBranch.unmarked` → `Chunk.global_unmarked_res`, `borrowsIntoUnmarkedBranch`). 이름으로 빌린 안쪽 갈래는 표시를 물려받는다.
  - 오탐: `for` 머리가 뿌리 전역 전체를 표시해 `for S.rows[i] |x|: S.seen.append(x)`가 panic. 이제 `scope` 호출의 수신자
    자리(`markLoopGlobalCall`, `M['a']` · `S.rows[0]`)를 표시하고, 호출 없는 경로는 `markLoop`에 맡긴다.
  - 오탐: N-51로 마지막 사용 판정(`lastNamingStmt`)의 텍스트 일치가 실행 시간 panic을 좌우하게 됐다. 주석과 문자열의 글자 부분을
    빼고 센다(`codeText`).
  - `keptAnchor`가 `[N]T` 전역의 원소(`gg := &GV[0]`)도 받고 벡터를 앵커로 한다.
  - 남은 것(둘 다 아래 세션 3에서 고침): N-52(리스트 원소 통째 대입의 쓰기 검사), N-53(전역 자리 빌림의 갈래 · 다중 선언 · 클로저 · out 매개변수 흐름).
    오탐(안전 쪽): 읽기만 하는 `cfg := &Config`가 살아 있는 동안 `Config`의 필드를 바꾸면 panic.
- 세션 3(N-52): 리스트 원소 통째 대입은 `@set_index` 호출로 낮춰져 쓰기 검사(`checkWrite`)를 거치지 않았다. 옛 원소가 메모리를
  관리하면 수신자 자리(`G.es`)로 `checkWrite`를 부른다. `@index_addr` 원소 자리(`G.es[0].tags = {}`)의 앵커도 컨테이너라 표시가
  같다. 시험 `alias_global_elem_set_panic`, `alias_global_elem_set_loop_panic`.
- 세션 3(N-53): 전역 자리 자체의 빌림(`&G`, `&G.xs`)은 참조 뒤 자리가 아니라 `alias_created`에 오르지 않는다(오르면
  `checkBranchArg` · `checkNoLaterCall` 등이 함께 반응한다). 따로 `Chunk.alias_global_created`에 적고 두 곳만 읽는다.
  `keptPlaces`의 되돌아가기(지역 바인딩의 갈래 값 · `?else` · `_multi`)와 `markLoopBranches`(갈래 값 순회). 갈래 순회를 알아보는
  `readsBranchResult`는 `global_place_res`의 숨은 지역도 본다.
  - 인자 쪽: `borrowsGlobalPlace`가 안쪽 갈래의 숨은 지역을 따라가고(중첩 갈래), `borrowsIntoGlobalBuffer2`가 옵션 갈래의
    `.?`(`.unwrap_addr`)를 지난다. 둘 다 N-50과 같은 컴파일 오류가 된다.
  - out 매개변수: `addFieldBorrowLoan`이 주인 없는 빌림(`&G`)이면 일찍 돌아가 표시가 없었다. 이제 받는 지역에
    `keepLocalBorrow`(주인 `NullId`, 지역이 살아 있는 동안).
  - 클로저: 표시는 지역의 마지막 사용(`lastNamingStmt`)에서 끝나는데 lambda는 그 뒤에 돌 수 있다. 표시를 가진 지역
    (`holdsMark`)의 캡처는 컴파일 오류. 참조 뒤 자리를 빌린 지역(`xs := &h.xs`)도 같다. 표시를 lambda의 수명까지 늘리는 안은
    lambda 값이 복사 · 이동되는 흐름을 따라야 해서 하지 않았다.
  - 시험 `alias_global_branch_local_panic`, `alias_global_place_branch_loop_panic`, `alias_global_multi_decl_panic`,
    `alias_global_out_param_panic`, `global_branch_option_arg_error`, `lambda_capture_global_borrow_error`.
- N-52 리뷰(Fable): 참조 수신자(`p[0] = v`, `p ^[]E`)는 컨테이너 자리가 아니고, 캡처된 수신자는 주소가 없어 'TODO: captured'
  컴파일 오류가 났다(회귀). 둘은 `checkWrite`를 건너뛴다(`alias_ref_list_elem_set`). 같은 리뷰가 찾은 N-54(참조 리스트의 원소
  앵커), N-55(span 원소 통째 대입), N-56(버퍼를 나눠 가진 `[]T` 사본)은 등록부에 남겼다. 오탐: 전역 리스트 값 순회 중 원소
  교체가 panic(지역은 전부터 컴파일 오류라 규칙을 맞춘 것으로 보고 문서화).
- 세션 3(N-54): 자동 역참조한 참조 수신자(`p[0]` of `p ^[]E`)의 `@index_addr` 첫 인자는 `address_of`가 아니라 참조 그 자체라
  앵커가 없었다. `anchorOf`는 참조를 `holdPointer`로 잡고 그 대상 `deref`를 새로 만들어 앵커로 한다(`p.*[0]`과 같은 범위).
  순수 함수인 `findAnchor`는 IR을 만들 수 없어 참조 자체를 돌려주고, 표시하는 두 곳(`holdPlace`, `markLoopBranches`)이 사본을
  `refTarget`으로 감싼다. 시험 `alias_ref_list_elem_panic`, `alias_ref_list_local_panic`.
- 세션 3(N-55): span 매개변수의 원소 통째 대입은 이미 컴파일 오류였다(`span_assign_managed_error`). 호출이 돌려준 span
  (`G.es.span()[0]`, `scope` 메서드의 `[&]E`)은 `placeThroughShared`의 호출 갈래가 `@index_addr`만 봐서 빠졌다. 이제 바깥쪽
  (`inside`)에서 만난 span 타입 호출 결과를 `.span`으로 본다. 시험 `span_call_assign_managed_error`.
- N-53 리뷰(Fable) 반영:
  - 오탐(회귀): 문장의 모든 `&G`를 줍던 탓에 조건 · 인자로만 쓴 `&G`(`if (cnt(&G) > 0) &d else &d2`)가 지역을 전역 표시로
    묶었다. 머리의 `&G`가 본문 문장으로 새기도 했다(`created` 비교가 `alias_created` 길이라). 이제 `noteBranchValue`가 전역
    자리를 빌린 갈래 값만 적고, 시작점은 `alias_global_created` 자신의 길이(`StmtMark.global_created`,
    `Chunk.alias_stmt_global_created`)로 거른다. 다중 선언은 `holdPending`이 살아 있는 숨은 지역(`_multi`)의 값도 되짚어 닫는다.
  - 구멍: 값에 다른 자리가 보이면(`W2{a=&K, b=if ...}`) 되돌아가기를 건너뛰었다. 값이 문장과 함께 끝난 지역을 읽으면
    (`readsGoneLocal`) 되돌아간다. 참조 쪽(`W2{a=&h.*, b=if (c) &k.* else &k.*}`)도 같이 닫힌다.
  - 구멍: callee가 `&&` 매개변수에 `&G`를 쓰면(`out.p = &G`) 호출자가 표시할 근거가 없다. `return &G`처럼 callee 쪽 컴파일
    오류. 지역 빌림(`o := &&w; o.p = &G`)은 그 빌림이 가리키는 지역(`borrow_via` · `parent_local`)이 표시를 든다.
  - 동작 변화: `for (if (c) &G else &G).items() |x|`가 컴파일 오류에서 실행 시간 표시로 바뀌었다(`readsBranchResult`가
    `global_place_res`를 봄). 본문의 변경은 panic으로 잡혀 건전하다.
  - 남은 오탐: 다시 묶어 표시가 끝난 지역(`var gg &H = &G; ...; gg = &d`)도 lambda 캡처가 거부된다(`holdsMark`가 항목만 봄).
  - 시험 `alias_global_cond_borrow`, `alias_global_literal_branch_panic`, `global_out_param_store_error`.
- 세션 3 리뷰(Fable, N-54 · N-55 · `prev`) 반영:
  - 회귀: `findAnchor`가 참조 수신자에 참조 자체를 돌려주고 표시 쪽이 `^T` 타입이면 무조건 `deref`로 감싸, 원래 앵커였던
    `^T` 필드 슬롯(`r := &a.n.r`)의 표시가 대상 리스트로 옮겨 갔다(슬롯을 든 객체가 해제돼 use-after-free). 이제 `findAnchor`는
    인덱스 호출(`@index_addr(p, 0)`)을 돌려주고 `cloneAnchor`가 그 경우에만 `p.*`를 만든다(`alias_ref_field_slot_borrow`).
  - 구멍: 한 대입이 주인 둘을 주면(`prev = if (c) x else &d[0]`) 첫 주인만 봐 완화가 둘째를 가렸다. 이제 얻은 주인마다
    검사한다(`checkLoopOwner`, `borrow_loop_prev_two_owners_error`). 주인이 참조 · 포인터면 완화하지 않는다(`for p.* |&x|`,
    루프 표시가 끝난 뒤 다른 참조로 바뀔 수 있다. 같은 뿌리의 기존 구멍 N-57은 2026-12-22에 닫음, 끝 절).
  - 구멍: callee가 매개변수 대상의 지역 재빌림으로 `&G`를 쓰면(`o := &&out.*; o.p = &G`) 통과했다. 빌림 지역을 따라 올라가
    출처가 함수 밖이거나 매개변수면 같은 컴파일 오류(`global_out_param_reborrow_error`).
  - 남은 것: `getRef()[0] = E{...}`(N-54 행), N-57, N-58(다중 대입 재묶음의 컴파일러 panic, 2026-12-13 고침: `borrowOwner`가 주인 없는 `_multi`를 주인으로 치지 않는다), 조건 인자 안쪽 갈래의 오탐
    (`cnt(if (c) &G else &K)`), 블록 안 `o := &&w; o.p = &G` 오류 문구가 '... past this block'으로 나옴.
- (2026-12-22 대부분 고침, '버퍼를 나눠 가진 슬라이스의 실행 시간 표시' 절) N-56(`[]T` 사본의 버퍼 공유)은 고치지 않았다. 사본이 버퍼를 나누는 것은 결정(`project_slice_append_aliasing.md` 결정 4)이고,
  이름 단위 검사로는 닿지 않는다. 고친다면 원소 쓰기 때 사본(쓰기 시 복사)이나 버퍼 단위 표시가 필요해 1.0 전 설계 항목으로 둔다.

## 마감 판정 (2026-12-13, 마감 계획 세션 3)

빌림 마감 계획(세 세션)의 끝에서 남은 항목을 이렇게 정했다. 열린 구멍과 안전 쪽 오탐은 등록부 N-행과 `docs.md`에 한계로 둔다.

- 안전 쪽 오탐은 고치지 않는다. 모두 컴파일 오류나 panic으로 거절하는 쪽이라 건전성은 지키고, 고치려면 갈래별 흐름을 더
  정밀하게 따라야 해 꼴 대조가 늘어난다(N-42 때 멈춘 이유와 같다).
  - `ident(if (c) &h.xs[0] else first_of(&h))`, 조건 안 갈래 값의 과포함.
  - 읽기만 하는 `cfg := &Config`가 사는 동안 `Config` 필드 변경이 panic(N-51의 표시는 읽기 · 쓰기를 가리지 않는다).
  - 갈래 안에서 길이만 읽은 안쪽 갈래의 표시, `get_or_put` 결과에 프로그램 메서드 호출 오류.
  - 다시 묶어 표시가 끝난 지역의 lambda 캡처 거부(N-53 리뷰 D), 전역 리스트 값 순회 중 원소 교체 panic(N-52 리뷰 R2).
- `deepRef`의 꼴별 갈래는 남긴다. 식 자체 경로(`return &hr.next.?.xs[0]`)를 보는 데 쓰이고, 지역 흐름은 빌림 검사기의 깊은
  비트 전파(N-42 결정)가 맡는다. 새 꼴을 더하지 않는다.
- (2026-12-23에 뒤집음, 끝 절 'trait 객체 span의 순회') N-43의 trait span 순회(`for d.items() |x|`)는 한계로 둔다. 표시하려면 `heap.Trait.impl` 객체 주소와 헤더 type id로 크기를
  찾는 VM 쪽 조회가 필요하다. 컴파일 오류로 막으면 흔한 유효 코드를 거부한다. `docs.md` trait 절에 적었다.
- (2026-12-22에 뒤집음, 실행 시간 표시로 대부분 막음) N-56(`[]T` 사본의 버퍼 공유)은 1.0 전 설계 항목으로 둔다(위 세션 3 절).
- 대입 뒤 `break`, 앞 원소 기억(`prev`)은 완화했다(`project_borrow_model.md` N-46 절).

## span 원소 빌림의 주인 (2026-12-13, findings N-45)

- 빌림 검사기는 주인을 `ExprResult.parent_local`로 잇는다. `Span.@index_addr`(`ConstSpan`도)는 raw `Ptr[T]`를 돌려줘 주인이
  없었고, `&sp[0]`은 주인 없는 `&T`가 되어 `bindBorrowLocal`이 아무것도 세지 않았다. `^T`와 무관하게 값 지역만으로 뚫렸다
  (`sp := xs.span(); r := &sp[0]; xs = {...}`, `&xs.span()[0]`, `&h.items()[0]`).
- 고침: `sema_access.semaIndexExpr`가 span 수신자의 `@index_addr` 포인터 결과에 수신자의 `parent_local`을 단다. `r`의 주인은
  `borrowOwnerOf(sp)` = `xs`가 되고, `sp`의 빌림이 끝나도 `r`의 빌림이 `xs`에 남는다. N-43 리뷰가 처음 본 `_temp` 가설
  (`semaEnsureAddressable`의 숨은 지역에 `bindBorrowLocal`)은 틀렸다.
- 빌림을 가진 span 지역은 건너뛰고 그 `parent_local`로 올라간다(span 매개변수처럼 주인이 없으면 그 지역). 원소는 span
  지역이 아니라 span이 빌린 메모리에 있다. 첫 판은 span 지역을 주인으로 두어 안쪽 블록의 `row := rows[i].span()`에서
  `best = &row[j]`가 '`best` can not outlive `row`.'로 거절됐다(Fable 리뷰).
- 리뷰: 남은 구멍 · crash · 누수 없음. 함께 닫힌 꼴: `&sp[1..][0]`, `B{r=&sp[0]}`, `if` 식 갈래, `for vv |s|: keep = &s[0]`,
  `if o |s|:` 캡처. 그대로인 거절: `fn fill(out &&B, scope s [&]str): out.r = &s[0]`('The value behind `out` cannot
  outlive `s`.', `out.sp = s`와 같은 기존 규칙). `[&const]T`는 `@index_addr`가 없어 `&cs[0]`부터 거절된다.
- 테스트: `borrow_span_elem_error`, `borrow_span_call_elem_error`, `borrow_span_elem`.

## 깊은 빌림을 빌림 검사기가 전파 (2026-12-13, findings N-42)

- 사용자 결정: 꼴별 대조(`deepRef`에 IR 꼴을 하나씩 더함)를 멈추고 빌림 검사기의 전파에 비트를 얹는다.
- 비트: `Local.borrow_deep`(지역의 빌림이 `scope` 매개변수가 아닌 `^`를 지남)과 `BorrowOwner.deep`(문장이 짓는 값의 부분이
  그런 빌림, 메시지용 IR 식). 판정은 `sema_alias.valueDeep`: `deepRef`(식 자체의 경로) 또는 값을 읽어 온 지역
  (`recParentLocal`)의 비트. `deepRef`의 `.local` 갈래도 비트를 본다.
- 전파: `bindBorrowLocal`(값 · 문장의 갈래 부분으로 다시 계산, 재대입이면 새 값으로), `addFieldBorrowLoan`(필드 대입은
  더하기만), `noteBorrowValue` · `noteBorrowLocal`(갈래 · 리터럴 · 클로저 부분에 `deep` 항목), `declareHiddenLocal`(`_opt`
  같은 숨은 지역이 초기값의 비트를 받음, `if` · `while` 캡처는 그 지역에서 읽음), `unbindBorrowLocal`이 지움. 루프 캡처는
  `noteDeepCapture`가 비트를 켠다.
- 합류: `sema_assign`의 지역 재대입은 지역이 현재 블록 밖에서 선언됐으면 전의 비트를 유지한다(owner의 `kept` 규칙과 같음,
  `if c: y = p`).
- 루프: 단일 패스라 back-edge(`q = p; p = x`가 다음 반복에 `q`로 옮김)를 못 본다. 루프 안에서 바깥 지역의 비트는 늘기만
  하므로(합류 규칙), 루프 앞 지역이 루프 안에서 처음 깊어지면 오류로 한다(`checkLoopDeep`, 재대입 · 필드 대입). 루프 안
  지역은 반복마다 새로 선언돼 해당 없다. 같은 back-edge 구멍이 owner 검사에도 있다(findings N-46, 이번 변경 전부터).
- 검사: `checkReturnOwners` 끝의 `checkReturnHops`가 `valueDeep(expr)`, 문장의 `pendingDeep`, `deepCreated` 순으로 본다.
- 걷어낸 것: `Chunk.alias_deep_locals`(루프 캡처 목록과 `checkHoldOutlives`의 복사 이어 적기), `AliasHold.deep`(hold로 깊은
  지역을 찾던 것). 둘 다 재대입해도 남아 오탐을 냈다.
- 비용: `Local`이 한 워드 늘었다(64비트 80 → 88, 32비트 60 → 64, runtime safety 기준). `valueDeep`은 `scope` 함수의
  `borrow_only` 값에서만 일한다.
- 테스트: `scope_return_deep_{borrow_of_borrow,struct_borrow,if_value,else_local,result_else,option_conv,vector,
  multi_assign,switch_capture,while_capture,branch_join,loop}_error`, `scope_return_deep_reassign`.
- Fable 리뷰(2026-12-13): 갈래 안 재대입이 비트를 지움(5꼴), 루프 back-edge(2꼴)를 찾아 위 두 규칙으로 막았다. 프레임
  지역의 같은 back-edge는 N-46. `borrow_pending`의 `owner = NullId` 항목은 모든 독자가 건너뜀을 확인, 오탐 못 찾음.


## 버퍼를 나눠 가진 슬라이스의 실행 시간 표시 (2026-12-22, findings N-61, N-56)

`[]T` 사본 · 범위 · 인자는 원소 버퍼를 나눠 갖는데(`project_slice_append_aliasing.md` 결정 4) 빌림 검사기는 이름 단위로
셌다. 그래서 `t := &xs[0][0]; v := xs[0..1]; v[0] = {...}; print(t.*)`가 통과하고 해제된 메모리를 읽었다.

### 버린 안: 정적 묶음 (커밋 500a6faf, 되돌림)

같은 함수의 슬라이스 지역을 사본 · 범위 관계로 묶어(`Local.buf_group`) 원소 쓰기 · `&&`를 함께 검사했다. Fable 리뷰가 같은
함수 안에서도 통과하는 꼴 여섯을 재현했다: `move`로 옮긴 값(오류 문구가 권한 수정이 검사를 껐다), 따라가지 못한 오른쪽 값이
묶음을 지움, `if` · `switch` 식 · 다중 선언 · 옵션 캡처, 메서드 안 `w := self.xs`, `r.* = xs`, 원소 사본 `row := rows[0]`.
루프는 단일 패스라 읽기와 쓰기를 가리지 못해 창(window) 패턴 같은 정상 코드가 오류였다. 함수 인자 · 구조체 · 반환값은 처음부터
못 닿았다. 사용자 결정(2026-12-22): 실행 시간 주소 표시로 간다.

### 결정

- 단위는 슬라이스가 보는 원소 전체다: `xs.ptr`부터 `xs._len * size(T)`까지. 인덱스 없이 다시 읽을 수 있어 문장이 끝난 뒤
  표시할 수 있고, 빌림 검사기의 단위(이름 전체)와 같다. 원소가 관리형인 슬라이스만 다룬다(관리형이 아니면 제자리 쓰기).
- 표시(`sema_alias.holdSliceBuffers`): 문장이 원소 빌림을 지역에 담으면(`keepLocalBorrow`가 모은 것) 빌린 자리에서 뿌리까지
  지나는 관리형 슬라이스마다 `_mark` 지역을 둔다(`t := &zs[0][0][0]`은 `zs`와 `zs[0]`). 경로는 필드 · `.*` · `.?` · 상수나
  지역 인덱스의 `@index_addr`만 다시 읽는다(`slicePath`, `cloneSlicePath`). 다른 인덱스(`xs[f()]`) 아래의 슬라이스는 건너뛴다.
  `if` 식처럼 숨은 지역에서 읽은 값은 그 문장이 쓴 원소 빌림(`Chunk.alias_slice_created`)으로 찾는다. 끝은 기존 `AliasHold`
  (주인을 빌린 지역이 없어지면, 아니면 블록 끝)와 같다.
- 루프: `for xs |&x|`는 루프 동안 공유 표시 하나(`markLoopSlice`). `for xs |&&x|`는 파서가 `x := &&xs[i]`로 푸는데, 반복마다
  표시하면 ReleaseFast에서 2.8배 느려져 루프 앞에서 독점 표시 하나를 두고(`markExLoopSlice`) 루프 안의 같은 경로 표시는
  건너뛴다(`Chunk.alias_loop_slices`). 복사 캡처(`for xs |x|`)는 표시하지 않는다(캡처가 사본이라 안전).
- 검사: 원소 쓰기는 그 원소를 담은 슬라이스(잎에 가장 가까운 것)가 보는 범위로 `@borrow_check`. `@set_index` 경로는 수신자
  슬라이스로(`checkSliceWrite`), `@index_addr` · 필드 · `p.*` 쓰기는 `checkWrite` 안에서(`checkSliceElemWrite`).
- 원소를 `&&` 인자 · 수신자로 스크립트 함수에 넘기면(`ys[0].reset()`) 표시 대신 검사 하나. 표시(push/pop)는 원소 수신자
  호출(`xs[i].get()`)을 3배 느리게 해 버렸다. 그래서 `&` 인자는 표시하지 않는다.
- builtin 모듈이 raw 포인터로 버퍼 원소를 쓰는 곳(`reverse`의 `buf[i] = buf[j]`, `Slice.@set_index`의 `self.ptr[idx] = val`)은
  기존 포인터 쓰기 검사를 건너뛴다. 버퍼 표시가 생기며 처음 겹치게 됐고, 프로그램의 쓰기는 쓴 자리에서 이미 검사했다.
  템플릿 인스턴스 본문은 다른 청크에서 분석되어 노드의 원본 청크로 판정한다.
- 문구: 루프가 `&&`로 표시한 자리도 있어 독점 표시와 겹친 빌림은 'a call or a loop up the stack'.

### 비용 (ReleaseFast, 3백만 회, 2026-12-22)

| 꼴 | 전 | 후 |
| --- | --- | --- |
| `xs[i] = s` (관리형 원소 쓰기) | 77 ms | 61 ms |
| `xs[i].bump()` (`&&` 원소 수신자) | 30 ms | 46 ms |
| `xs[i].get()` (`&` 원소 수신자) | 30 ms | 30 ms |
| `for xs \|&&e\|` | 31 ms | 31 ms |
| `for xs \|&e\|` | 41 ms | 41 ms |

### 두 번째 리뷰 (2026-12-22)

Fable이 19abbb92에서 새 구멍 일곱을 재현했다. 고친 것:
- `for rows[0] |&r|`가 순회 대상만 표시해 `v := rows; v[0] = {...}`가 순회 중인 슬라이스를 해제했다(Debug segfault).
  루프도 바깥 슬라이스를 공유로 표시한다(`markOuterSlices`).
- `t, i = &rows[i][0], 1`처럼 같은 문장이 인덱스 지역을 바꾸면 문장 뒤에 다시 읽는 경로가 다른 원소를 가리켰다.
  `ir.Buffer.local_writes`가 문장이 대입하거나 `&&`로 빌린 지역을 적고, 그런 인덱스를 다시 읽어야 하면 컴파일 오류다.
  인덱스를 숨은 지역에 담는 방법은 평가 순서를 바꿔야 해 고르지 않았다.
- `|&&x|` 루프 안 람다의 지역이 IR id가 같아 루프 표시로 오인되어 표시가 빠졌다. `LoopSlice.proc`로 같은 함수만 본다.
- 다시 읽을 수 없는 슬라이스에 쓰기(`v[k - 1][0].tags = ...`)가 검사 없이 지나갔다. 다시 읽을 수 있는 가장 가까운 바깥
  슬라이스(`v`)로 검사한다. 빌림 표시가 경로의 바깥 슬라이스도 표시하므로 사본이 겹친다. 거친 쪽 판정이다.
- 맵 값의 슬라이스(`&m['k'][0][0]`)가 표시되지 않았다. 문자열 상수 인덱스도 다시 읽는 경로로 받는다.
- 세 번째 확인(2026-12-22): 순회 대상이 계산 인덱스 아래면(`for rows[k - 1] |&r|`) 루프가 바깥 슬라이스도 표시하지
  않았다(Debug segfault). 대상을 표시할 수 없어도 바깥은 표시한다. str 변수 키와 계산 키 맵을 거친 쓰기는 구멍으로 남긴다.

### 남은 것

- 안전 쪽: 원소 하나의 빌림이 슬라이스가 보는 원소 전체를 표시해 사본의 다른 원소 쓰기도 panic이다(`first := &xs[0];
  rest := xs[1..]; rest[0] = ...`). `&&` 원소 호출은 메서드가 관리형 값을 바꾸지 않아도 panic이다.
- 비용 추가(두 번째 리뷰 측정): 루프 안에서 원소 빌림을 지역에 담으면 반복당 약 25 ns(표시 push/pop), 짧은 `|&x|` 루프를
  여러 번 시작하면 루프당 약 25 ns.
- 구멍: 호출이나 계산 키의 맵이 돌려준 슬라이스에 쓰기(`id(xs)[0] = v`, `m[key][0] = v`, 바깥 슬라이스가 없음), 문자열
  리터럴이 아닌 맵 키 아래의 슬라이스(`&m[key][0][0]`, 키가 문장의 숨은 사본 지역이라 다시 읽을 수 없음), `scope` 함수가 인자 아래에서 돌려준 빌림
  (`first(&rows)`가 `&rows[0][0]`을 돌려줌, 2026-12-23 N-172에서 고침), 상수 · 문자열 · 지역이 아닌 인덱스 아래의
  슬라이스(`&xs[f()][0][0]`의 `xs[f()]`), 안쪽 블록에서 바깥 지역에 담은 빌림(표시가 블록과 함께 끝남, 정적 오류로 막으면 `if better: best = &xs[i]` 같은 흔한 코드가 막힌다), `&` 인자로 넘긴 원소를 callee가
  다른 사본으로 바꾸는 것, 원소를 `&&`로 받은 callee가 그 안을 빌린 채 다른 사본을 쓰는 것.
- 테스트: `memory/slice_share`, `slice_share_range_panic`, `slice_share_copy_panic`, `slice_share_arg_panic`,
  `slice_share_ex_elem_panic`, `slice_share_after_ex_panic`, `slice_share_nested_panic`, `slice_share_loop_panic`,
  `slice_share_ex_loop_panic`, `slice_share_loop_outer_panic`, `slice_share_loop_index_panic`, `slice_share_index_change_error`,
  `slice_share_lambda_loop_panic`, `slice_share_index_expr_panic`, `slice_share_map_panic`.

## 루프 캡처를 루프 뒤까지 담기 (2026-12-22, findings N-57)

`for p.* |&x|: prev = x` 뒤 `q.* = {}`가 `prev`의 대상을 해제했다. 루프 표시는 루프와 끝나는데 `prev = x`는 캡처 `x`만 읽어
`keepLocalBorrow`가 자리를 찾지 못했다.

- 결정: 컴파일 오류. 안쪽 블록의 `prev = &p[i]`(`checkHoldOutlives`)와 전역 리스트의 루프가 이미 오류라 같은 규칙으로 맞춘다.
  `l := &p.*`로 먼저 빌리면 표시가 `l`의 빌림이 끝날 때까지 가므로 우회가 한 줄이다.
- 구현: 루프 표시를 캡처의 holder로 적는다(`noteLoopCapture`, `AliasHolder.loop`). 복사(`y := x`) · 일부(`&x.n`) · 컨테이너는 기존
  출처 추적이 옮긴다. 빌림 아래를 도는 안쪽 루프(`for h.xs |&x|`)는 표시가 없어 그 빌림의 holder를 물려받는다. 람다 캡처도 기존 검사(`holdsMark`)에 걸린다. 빌림을 담지 않는 값(`last = z.?.*`)은 보지 않는다.
- 버린 안: 루프 표시를 바깥 블록으로 늘리기. 루프 숨은 지역(`_ref`, `_mark`)의 블록을 옮겨야 하고, 본문이 경로(`h.m`)를 바꿀 수 있어
  루프 뒤에 다시 읽어 표시할 수도 없다.
- 슬라이스 버퍼 표시(`markLoopSlice`)는 넣지 않았다. 지역 리스트의 `best = x`는 흔하고, 사본을 거친 변경은 위 '남은 것'의 구멍이다.
- 테스트 `memory/alias_loop_prebind`, `alias_loop_prebind_panic`, `alias_loop_capture_error`, `alias_loop_capture_ref_error`,
  `alias_loop_capture_lambda_error`, `alias_loop_nested_capture_error`.

## trait 객체 span의 순회 (2026-12-23, findings N-43)

`for d.items() |x|`(`d ^Dyn[Fst]`)의 본문이 다른 참조로 객체를 바꾸면 해제된 버퍼를 읽었다. 0.5.13 재판정에서 "문서화된 한계"가
segfault임을 확인하고 한계 결정을 뒤집었다.

- 결정: 구체 타입과 같은 실행 시간 표시. 컴파일 오류는 흔한 유효 코드를 거부하므로 버린다. 대상 크기는 정적으로 모르지만
  `^Dyn[T]`의 둘째 워드가 힙 객체이고 헤더에 타입 id가 있어 실행 시간에 안다(`@dyn_size`).
- 구현: 처음에는 루프만 표시했고(`markLoopTrait`), N-158 ~ N-160을 고치며 아래 절의 호출 표시로 바꿨다.
- `&Dyn[T]` 인자(`f(&h.*)`)는 `&T` 인자와 같이 호출 동안 표시한다(`markCallArgs`). 그래서 `&Dyn` 수신자의 순회는 빌려준 쪽의 표시가 맡는다.
- 그대로 둔 것: 지역이나 대상을 바꿀 수 있는 호출이 trait 결과 빌림을 담는 것과 갈래 값의 순회(`for (if (c) d.items() else ...)`)는 여전히
  컴파일 오류다. 같은 실행 시간 표시로 풀 수 있지만 오탐 쪽이라 급하지 않다.
- 테스트 `memory/alias_trait_span_loop`, `alias_trait_span_loop_panic`, `alias_trait_span_elem_loop_panic`, `alias_trait_res_span_loop_panic`,
  `alias_trait_borrow_arg_panic`.
- 커밋 뒤 보안 리뷰 반영: `&Dyn[T]` 변환(`.trait`)을 빌림 추적 전체(`wrappedPlaces` · `scopeReceiver` · `collectPlaces` · `sourceLocals2`)가
  `&T`처럼 지나간다(`f(W{d=&h.*})`, `use(its(&h.*))`). 테스트 `alias_trait_struct_arg_panic`, `alias_trait_scope_arg_panic`,
  `alias_trait_struct_iter_panic`, `alias_trait_option_iter_panic`, `alias_trait_receiver_replaced`, `alias_trait_borrow_values`.
- 리뷰가 찾은, 이 변경 전부터의 구멍은 N-158 ~ N-163으로 등록했다.

## trait 호출의 수신자 표시 (2026-12-23, findings N-158 · N-159 · N-160)

루프만 표시하면 기본 메서드가 `self.items()`를 도는 동안(N-158)과 같은 문장의 뒤 피연산자(`d.items()[wipe(h2)]`, N-159)가 비었다.

- 결정: `^Dyn[T]` 수신자의 모든 trait 호출이 구체 타입의 `^T` 수신자처럼 객체를 표시한다. 빌림을 돌려주는 호출의 표시는 문장 끝까지
  간다. 규칙이 구체 타입과 하나가 되어 루프 전용 표시는 없앴다.
- 구현: `sema_alias.markCallArgs`가 수신자 자리에서 `markTraitReceiver`를 부른다(`Chunk.call_marks`, `endCallMarks`). 대상 크기는 실행 시간에
  헤더로 안다(`@borrow_mark_dyn`). 수신자가 지역이 아니면 숨은 지역에 잡고, 빌림을 돌려주는 메서드면 프로그램 지역도 잡아 본문의
  `d = 새 값`이 순회 중인 객체를 해제하지 않는다(`sema_call.holdTraitReceiver`).
- 순서: 수신자를 읽고, 인자를 평가하고, 표시하고, 부른다. 표시 전에 `sema_move.seqFlush`로 인자를 내리므로 객체를 바꾸는 인자
  (`d.put(grow(h))`)는 panic이 아니다. 인자가 수신자 자리를 바꾸면(`d.put('s', swap(&&d))`) 수신자의 복사가 처음 객체를 잡는다
  (`seqPushPlaceValue`). `placeRoot`는 참조 지역을 그대로 읽는 피연산자를 참조 뒤가 아니라 지역으로 본다.
- 대가: 요소를 복사해 소유하는 반복 대상(`for []str{d.items()[0]} |x|`)도 문장 끝까지 표시되어, 본문의 변경이 panic이다. `^H`와 같다.
- 갈래: 인자의 `if` 갈래 안 지역은 블록을 분석할 때 id를 받으므로, 그 뒤에 수신자를 잡으면 id가 어긋나 내부 오류가 났다. 블록을 열기 전에
  수신자와 관리하지 않는 값을 먼저 잡는다(`sema_move.seqFlushBlock`). 참조 지역을 읽기만 한 것은 그 지역의 변경으로 세지 않는다
  (`ir.BorrowRoot.read`): 호출마다 수신자를 복사하던 것이 없어져 한 식에 둘 수 있는 호출 수가 구체 타입과 같다.
- `^Dyn[T]`를 값으로 받는 `scope` 함수의 결과(`k := go(d)`)는 메서드의 결과처럼 지역에 담지 못한다. `scope` 인자를 빌리는 메서드
  (`d.sel(e.items())`)의 결과를 담으면 그 인자의 자리를 표시한다(`scopeReceiver`).
- `&T` 반환의 주인은 `scope d ^Dyn[T]` 매개변수일 때만 적는다(`isScopeDyn`). 필드(`self.d`)까지 넓히면 `&self.d.items()[0]`이 검사를
  지나간다(N-165의 자리).
- 자동 보안 리뷰 반영: `scope` 인자로 준 `^Dyn[T]`(`go(self.d)`, `viar(&self.d)`, `d.sel(&self.d)`, `go(self.h)`)의 결과를 반환하면 구체 타입처럼
  컴파일 오류다(`deepScopeArg`). `viar(&d)`의 결과를 지역이나 객체를 바꿀 수 있는 호출이 담는 것도 오류다. 값 인자의 복사는
  원본으로 되짚는다(`uncopied`). 테스트 `scope_return_trait_args`, `scope_return_trait_arg_error` · `ref_arg_error` · `conv_error` ·
  `method_arg_error`, `alias_trait_scope_ref_error` · `ref_arg_error`.
- 받아들인 제약: 갈래 앞의 자리 값이 숨은 지역을 하나씩 써서, 한 식에 수백 개면 지역 256개 한도에 먼저 닿는다. 겹친
  `k := d.sel(d.sel(e.items()))`는 안쪽 결과를 지역에 먼저 담으라는 오류다.
- 남은 것(전부터, 구체 타입도 같음. 모두 다음 절에서 고침): `!`를 거친 빌림의 반환(N-161), `scope`로 받은 참조의 결과를 도는 루프와 뒤 피연산자(N-162),
  `if` 식이 고른 빌림의 뒤 피연산자(N-164), 빌림 캡처를 거친 반환(N-165).
- 비용(ReleaseSafe, arm64 macOS, 본문이 덧셈 하나인 메서드를 300만 번): trait 호출 26 → 74 ns, 표시가 있던 구체 호출은 41 ~ 47 ns.
  본문이 있는 메서드에서는 묻히므로 받아들인다. 줄이려면 `@dyn_size`와 `@borrow_push`를 host 함수 하나로 합친다.
- 반환 검사(N-160): `call_trait`의 결과가 수신자나 `scope` 인자를 주인으로 갖는다(`traitCallResult`, `deepRef`). `^Dyn[T]` 필드 · 지역의 객체를
  빌려 반환하면 구체 타입과 같은 컴파일 오류다.
- 테스트 `memory/alias_trait_self_loop_panic`, `alias_trait_later_operand_panic`, `alias_trait_arg_order`, `scope_return_trait`,
  `scope_return_trait_field_error`, `scope_return_trait_local_error`, `scope_return_trait_stack_error`, `alias_trait_branch_args`,
  `alias_trait_scope_other_arg_panic`, `alias_trait_scope_value_error`.
- `scope` 호출 결과의 원소(2026-12-23, push 뒤 보안 리뷰): `go(d)`(`scope d ^E`)는 값으로 받은 참조라 스스로 아무것도 표시하지 않는다. 그 결과의 원소나 원소의
  span을 다른 호출이 받으면(`use(&go(d)[0], h)`, `use(go(d)[0].span(), h)`, `W{p=&go(d)[0]}`) 그 호출이 대상을 표시한다(`unmarkedPlacesUnder`). 경로를 따라가는
  `tempCallUnder`는 깊이 제한이 없다. 제한에 걸리면 검사 없이 지나갔다(필드 33단). `isParamRef`는 `scope` 매개변수와 타입이 다른 빌림 지역(`p := &self.d`)을
  매개변수로 보지 않는다.

## `scope` 호출 결과의 나머지 길 (2026-12-23, findings N-161 ~ N-165 · N-167 · N-168)

trait 수신자와 결과의 원소를 막은 뒤에도, 결과에서 값을 꺼내는 길과 표시가 없는 틈이 남아 있었다. 규칙은 둘이다.

1. 표시할 수 있는 자리는 실행 시간에 표시한다(panic). 담은 지역, 도는 루프, 값을 받는 호출이다. `!`의 payload, 필드, unwrap,
   임시 지역을 지나 호출까지 따라간다(`tempCallUnder`, `scopeReceiver`, `noteTempSrc`). 루프는 값 · `&^T` · `^Dyn[T]` 인자와 내장
   `span()`의 대상도 표시한다(`markLoopCalls`를 순회 값 계산 전후로 나눠 부른다. 자리를 복제하면 인덱스 호출이 두 번 돌 수 있다).
2. 표시할 수 없는 틈은 컴파일 오류다. 값으로 받은 참조를 쓰는 `scope` 호출, 내장 `span()`, 갈래가 고른 빌림은 뒤 인덱스 · 인자를
   계산하는 동안 표시가 없다. 그 뒤에 스크립트 코드를 부를 수 있는 식이 오면 거부한다(`checkUnmarkedLater`). 무엇을 바꾸는지는 보지
   않으므로 `go(r.h)[go(r.h).len() - 1]` 같은 맞는 코드도 거부된다. `twos(go(d), set(z))`에 있던 규칙과 같다. 메서드는 수신자를 문장
   끝까지 표시하므로 해당 없다.

- 결과가 수신자인 호출의 뒤 인자가 원본 지역을 `&&`로 빌리면 정적 충돌 검사에 걸린다(`ArgBorrows.hold`의 `scopeCallSource`, N-163).
- 반환 검사는 빌림 캡처와 호출 결과의 일부를 따라간다(`deepRef`, `deepPlace`, N-165).
- 테스트 `memory/alias_result_payload_local_panic`, `alias_loop_scope_*_panic`, `alias_loop_builtin_span_panic`, `alias_index_*_error`,
  `alias_branch_later_index_error`, `alias_scope_result_field_*_panic`, `alias_scope_elem_later_arg_error`, `alias_builtin_span_elem_panic`,
  `scope_return_*_behind_ref_error`, `alias_scope_call_valid`.
- `^Dyn[T]`를 값으로 받는 함수는 인자를 소유하고 돌아올 때 해제한다(`^T`는 부르는 쪽이 갖고 있다). 결과가 빌림이면 부르는 쪽이 참조를 하나 더
  문장 끝까지 갖는다(`holdScopeRef`). 표시는 호출 뒤에 시작한다. 함수가 돌아오기 전에 객체를 바꾸는 것은 맞는 코드다.
  trait 메서드의 수신자가 아닌 `scope` 인자(`s.sel(d)`)도 같다. 수신자는 `markTraitReceiver`가 붙잡는다.

## 함수 값 호출의 결과 (2026-12-23, finding N-169)

함수 값 호출(`call_ptr`, `call_union`)은 결과를 인자에 묶지 않는다. 실행 시간 표시만이 아니라 빌림 검사 전체(지역의 이동 · append, 지역보다 오래 사는 결과,
반환)가 지나갔다. 적은 함수 타입은 빌림을 반환할 수 없는데(`resolveFuncType`), `g := go`의 추론된 타입은 그 규칙을 지나쳤다.

결정: 함수 값 호출의 결과가 빌림이면 컴파일 오류다. 함수 값을 만드는 것은 된다. 부르는 자리에서 검사하므로 리스트의 원소, 메서드 값(`E.its`),
제네릭 함수가 받은 함수 값에도 걸린다.

- 다른 안: 함수 값의 시그니처(`scope_param_idx`)로 검사 전체를 확장하는 것. 검사 자리 약 20곳이 `Func`를 보고, 적은 함수 타입에는
  `scope`를 쓸 문법도 없다. 필요하면 그 문법과 함께 연다.
- 테스트 `memory/func_value_borrow_result_*`.

## 선언문의 임시가 해제될 때 (2026-12-23, finding N-148)

지역에 담은 빌림은 문장 끝(`endStmtHolds`)에 표시된다. `r := &h.xs[idx(^T{id=1})]`의 임시 `^T`는 선언의 `popLocals`에서 그보다 먼저 해제되어,
그 `@deinit`이 `h.xs`를 바꿔도 걸리지 않았다.

결정: 문장이 빌림을 지역에 담고(`alias_pending`) 임시의 해제가 스크립트를 돌릴 수 있으면(`destructMayRunScript`) 임시를 표시한 뒤에 해제한다
(`keepTemps`, `releaseKeptTemps`). 빌린 자리를 바꾸는 `@deinit`만 panic하고, 상관없는 `@deinit`이나 클로저 임시는 그대로 된다.

- 다른 안: 그런 임시가 있으면 컴파일 오류(`checkNoLaterCall`과 같은 정책). 처음 이렇게 했더니 캡처하는 람다를 받는 호출의 인덱스와 `^H`를 쓰는 기존 시험
  다섯이 거부됐다. 갈래 식(`if` · `switch`)은 갈래 끝에서 임시를 해제하므로 이 오류로 남긴다(`markDeinitLater`).
- `holdPointer`가 만든 `_ref`도 센다. 호출이 그 참조를 읽은 자리를 바꾸면(`&h.xs[b.q.swap(b)]`) `_ref`가 마지막 참조다(코드 리뷰에서 발견).
- `for`가 도는 갈래 식의 임시도 같은 오류다(`markLoopBranches`).
- 대가: 미룬 임시는 블록이 끝날 때까지 지역 번호를 차지한다. 그런 문장이 약 125개를 넘는 함수는 지역 256개 한도에 걸린다(전에는 약 250개).
- `scope h ^H` 함수의 `return &h.xs[qn(^Q{n=1})]`는 아래 절(N-170).
- 테스트 `memory/alias_local_temp_*`, `memory/alias_loop_branch_temp_deinit_error.cy`.

## 빌림을 반환할 때의 해제 (2026-12-23, finding N-170)

`return`은 값을 계산한 뒤 함수의 지역과 임시를 해제한다. 참조를 값으로 받는 `scope h ^H` 함수는 부르는 쪽이 대상을 표시하지 않으므로, 그때 `@deinit`이
`h.xs`를 바꾸면 반환한 빌림이 매달렸다. 빌림을 담은 지역(`return r`)의 표시도 더 오래된 지역보다 먼저 풀렸다.

결정: 빌림을 담은 값의 `return`은 (1) 해제가 스크립트를 돌릴 수 있으면 참조 뒤 자리와 관리형 슬라이스의 원소를 표시하고(`holdReturn`), (2) 반환값이 기대는
표시만 다른 지역을 모두 해제한 뒤에 푼다(`destructBeforeMarks`). 반환값이 기대는 표시는 새로 만든 것, 값의 출처 지역이 지닌 것(`return r`, `return &s[1]`), trait
메서드 호출이 만든 것이다. 같은 `return`의 뒤 호출이 자리를 바꿀 수 있으면(`return P{p=&h.xs[0], k=wipe(h)}`) 선언문처럼 컴파일 오류다.

- 출처는 옮겨 나간 지역(`return w`), 리터럴 · 옵션 · 분기 안의 값, span의 원소까지 따라간다(`valueLocal`, `sourceLocals2`). 지역에 담은 `r := &s[1]`도 이제
  `s`가 빌린 자리의 표시를 지닌다. 분기 안의 trait 메서드 호출은 분기와 함께 표시가 끝나므로 객체를 다시 표시한다(`collectUnheld`).
- 추적은 `return` 밖에서도 같다. 분기 안의 리터럴(`if (c) W{p=h.at(1)} else ..`), 옵션 변환(`?W(W{p=r})`), 빌림을 담은 벡터의 복사 순회(`for v |x|`)를 따라가고,
  span에서 복사한 값(`P{p=r, k=s[1]}`의 `k int`)과 span의 원소인 원시 포인터는 빌림으로 치지 않는다.
- 다른 표시는 지역의 순서대로 풀린다. 모든 표시를 미룬 첫 판은 함수가 자기 객체를 빌려 읽기만 해도(`d := ^Db{..}`, `return &h.xs[d.first().*]`) 그 객체의
  `@deinit`에서 panic했고, 해제된 주소가 다시 쓰이면 상관없는 객체의 변경도 막았다.
- 뒤 호출이 순수해도 오류다(`k=sq(3)`). 선언문의 규칙과 같다. 호출을 앞 문장으로 옮긴다.
- `switch`의 `|&x|` 캡처, 관리형 슬라이스 원소와 뒤 호출 · 부르는 쪽은 아래 절(N-171, N-172).
- 다른 안: 부르는 쪽이 `^H` 인자의 대상을 호출 동안 표시하는 것. 함수가 `h`를 바꾼 뒤 빌림을 반환하는 정상 코드가 panic한다.
- 오류로 나가는 길(`f()!`)은 빌림을 반환하지 않으므로 그대로다.
- fiber가 그 `@deinit`에서 취소되면 남은 지역과 표시를 pad가 해제한다(끝난 지역은 `.dead`로 두고 `return` 뒤에 되돌린다).
- 테스트 `memory/alias_return_*`, `concurrency/scope_return_borrow_cancel.cy`.

## `switch` 캡처와 `scope` 호출이 빌린 슬라이스 원소 (2026-12-23, findings N-171 ~ N-172)

`switch`의 빌림 캡처와 `scope` 호출의 결과가 가리키는 자리에는 실행 시간 표시가 없었다.

결정:

- 빌림 캡처(`|&x|`, 빌림을 담은 payload의 복사)가 있는 case는 순회가 control의 빌림에 거는 것과 같은 표시를 case 안에 건다(`collectCaptureMarks`로 모아
  `markCapture`로 만든다). 다른 case는 control을 바꿀 수 있어야 하므로(`case .n |n|: b.c = ...`) control이 아니라 case에 건다.
- 표시는 캡처를 마지막으로 적은 문장 뒤에 풀린다(`addCaptureEnd`). 적지 않은 캡처는 표시하지 않는다. `switch` 식이 캡처의 빌림을 값으로 내면
  받는 지역이 payload를 다시 표시한다(`noteCaptureValue`).
- `scope` 호출의 결과는 인자가 빌려 준 관리형 슬라이스의 원소를 표시한다(`collectArgSlices`). 함수 안을 보지 않으므로 결과 타입이 들어 있을 수 있는
  원소 타입만 고른다(`mayHold`). 리터럴 인자(`pick(W{p=&rs})`)와 순회(`for items(&rs)`)도 같다.
- 표시는 문장이 끝날 때 생기므로 원소의 빌림 뒤에 호출이나 변경이 있는 문장은 컴파일 오류다. 참조 뒤 자리의 규칙(`checkNoLaterCall`)을 그대로 쓴다.
- 값으로 받은 `scope` 매개변수의 메모리를 가리키는 빌림은 반환할 수 없다. 직접 적은 필드(`return &w.x`)만 막던 것을 원소 · 옵션 payload와 지역 · 리터럴 · 분기 ·
  순회 캡처를 거친 것까지 넓혔다(`valueDeep`이 `borrow_deep`과 같은 길로 나른다). 매개변수가 담은 빌림과 span은 그대로 반환된다.
- 다른 안: 값 인자의 지역을 결과의 주인으로 삼아 복사본을 살려 두는 것. 임시 인자(`pick(mk())`)에는 주인이 없고, 함수 안의 매개변수 복사본은 호출과 함께
  해제되어 원본이 버퍼를 나눠 가질 때만 우연히 맞다.
- 비용: 참조 뒤 control에 빌림 캡처가 있는 `switch` 한 번에 약 15 ns(표시 하나)가 더해진다. `&T`로 받은 control은 표시가 없어 그대로다.
- 대가: 뒤 호출이 순수하거나 목록이 한 번도 복사되지 않은 지역이어도 오류다. 결과가 다른 필드를 가리켜도(`t.count()`) 타입으로 고른 표시라
  복사본의 원소 변경이 panic한다. 부르는 쪽은 함수 안을 보지 않는다.
- 남은 것: 옵션 · choice · 벡터 · 맵 안의 관리형 슬라이스를 빌려 준 `scope` 호출(N-174), 빌림을 담은 리터럴을 바로 `switch`하거나 도는 것(N-175).
- 남은 것: 원소를 `&` 인자로 직접 넘기는 동안(`go(&rs[0][1])`, `add(pick(&rs), chg())`)은 표시하지 않는다(위 절의 한계와 같다).
- 테스트 `memory/alias_switch_capture_*`, `memory/slice_share_scope_*`, `memory/slice_share_later_call_*`, `memory/scope_return_value_*`.

## 숨은 지역에 담긴 span의 원소 (2026-12-24)

`one(&g.xs.span()[0])`은 span을 `_temp`에 먼저 담고, 호출을 표시할 때 그 초기값 안의 `g.xs`를 찾는다. 전에는 `holdPointer`가 초기값의
`g`를 나중에 선언되는 `_ref`로 바꿔 코드 생성이 실패했다('the code generator does not cover `address_of`'). 지역 `h`는 옮길 포인터가
없어 문제가 없었다.

- 이미 선언된 숨은 지역의 초기값에 있는 자리(`BorrowedPlace.declared`)는 바꾸지 않고, 경로를 복제해 참조를 한 번 더 읽는다(`anchorOf2`).
- 두 번 읽을 수 없는 경로는 컴파일 오류다(`readsTwice`): 프로그램의 호출, 계산한 인덱스, 값을 소유하는 키(`@index_addr`가 키를 값으로
  받아 첫 읽기가 놓는다), `hash` · `==`를 정의한 키의 맵.
- 두 읽기 사이에 참조를 바꾸는 코드는 `later` 검사가 막는다. 이 검사에서 빠져 있던 것을 채웠다: 프로그램이 정의한 `@init` · `@index` · `@index_addr`
  (`definedByProgram`), `hash` · `==`를 정의한 키의 맵 조회와 타입 인자가 프로그램의 코드를 부를 수 있는 내장 `@` 함수
  (옵션 · 구조체의 `==`인 `@eq`, `Display`의 `str(x)`, `Set[K]{...}`, `noteScriptCall`), 값 옵션의 payload(`refAnchored`).
- 암시적 복사(`@copy`)는 타입 인자가 아니라 복사가 닿는 값에 프로그램의 `@copy`가 있는지로 본다(`copyRunsProgram`): 필드, 옵션 ·
  choice · result의 payload, `[N]T`의 원소. 타입 인자로 보면 참조만 복사하는 `k := d.sel(e.its())` 같은 맞는 코드가 거부된다.
- 맵 값을 `scope` 호출에 빌려 줄 때(`one(via(&g.m[s]))`) 값을 소유하는 키가 두 번 해제되던 것은 키를 복사해서 읽는 것으로 고쳤다
  (`holdScopeKeys`). 표시는 호출보다 먼저 경로를 읽는다: 지나온 참조(`lastHopRef`), 참조의 대상(`ScopeReceiver.target`), trait 객체
  (`markDyn`). 키를 숨은 지역 `_key`에 담고, 경로의 키 인자는 그 복사가 된다(`copiedKey`). `takeGlobal`이 쓰던
  `sema_move.holdPlaceKeys`를 그대로 쓴다.
  - 경로가 키 뒤에서 참조를 지날 때만 담는다(`takesKey`). `g.v[s].name`처럼 값이 맵 안에 있으면 표시가 컨테이너만 읽는다.
  - `^T`나 함수인 키는 부르는 쪽이 해제하므로(`ownOrManageArg`) 복사하면 샌다. `holdPlaceKeys`도 복사하지 않게 고쳐, `takeGlobal`에
    있던 같은 누수(`G[p].append(f())`)가 없어졌다.
  - 원소의 주소를 지역에 한 번만 담는 방법(`holdScopeRef`가 계산한 인덱스에 쓰는 것)은 버렸다. 경로에서 컨테이너가 사라져, 맵 자체를
    바꾸는 것을 막는 표시와 전역 버퍼 검사가 맵을 찾지 못한다.
- 남은 것(이 변경 전부터 있음, 재현은 `docs/study/repro/n179_*` ~ `n181_*`):
  - N-179: 계산한 인덱스로 `^T` 원소를 빌려 주면(`swap(&es[i - 1])`) `holdScopeRef`가 원소의 주소를 담아 컨테이너 `es`를 표시하지
    않는다. 그 함수가 `es = {}`를 하면 해제된 메모리를 읽는다. 결과를 도는 `for`도 같다. 빌림을 돌려주는 함수만 그렇고, `int`를
    돌려주는 함수는 panic한다. 인덱스를 지역에 담으면(`j := i - 1`) panic하고, 원소를 담으면(`e := es[i - 1]`) 안전하다.
  - N-180: `r := via(&j.n)`은 `j.n`만 표시하고 그 대상은 표시하지 않는다. `collectPlaces`가 둘을 같은 노드로 적고 `holdPending`이
    노드만 비교해 하나로 본다. 뒤에 다른 이름으로 바꾸면(`j2 := j`, `j2.n.xs = {}`) `r`이 가리키는 메모리가 해제된다. 지역 `j`로
    바꾸는 `j.n.xs = {}`는 컴파일 오류다. `n := j.n; r := via(&n)`은 대상을 표시한다.
  - N-181: `h.hm[k] += 1`은 `hash`를 정의하고 메모리를 소유하는 키의 복사를 실행마다 하나씩 해제하지 않는다('Memory leak: 1 heap
    object ...'). 값의 필드(`h.hm[k].n += 1`)도 같다. 맵이 참조 뒤나 전역에 있을 때만 그렇고, 지역 맵, `str` 키, 문자열 리터럴로 만든
    키(`K{s='a1'}`)는 괜찮다. `h.hm[k] = h.hm[k] + 1`은 새지 않는다.
