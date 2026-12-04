# 전역 · `^` 뒤 자리의 빌림을 실행 시간에 검사한다 (2026-12-04)

상태: 결정(사용자, 2026-12-04, "실행 시간 배타성 검사"). 구현됨(2026-12-04, `src/sema_alias.zig`).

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
   'Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory: ...'.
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

- 빌림을 돌려주는 호출의 표시는 문장 끝까지 간다. `if first(&g.xs).* == 1: g.xs = {}`처럼 조건식에 있으면 본문의
  대입이 panic한다(안전한 쪽의 오탐, Fable 리뷰 2026-12-04). 값을 지역에 먼저 읽으면 된다.
- 지역에 담은 빌림(`r := &h.xs`)과 `scope` 함수가 돌려준 빌림은 그 문장 동안만 적힌다. 빌림 검사기는 마지막 사용까지
  살리므로 블록 끝까지 적으면 오탐이 생긴다. 필요하면 지역의 마지막 사용에서 지우는 방법을 따로 정한다.
- 스크립트 코드를 부르지 않는다고 본 builtin 메서드도 원소 타입의 `@deinit`이나 사용자 `hash` · `==`를 부를 수 있다
  (`sema_move.mayRunScript`와 같은 가정).
- 멈춘 generator · fiber가 가진 표시도 문구는 "a call or a loop up the stack"이다. 판정은 맞다.
