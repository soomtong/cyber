# 전역 · `^` 뒤 자리의 빌림을 실행 시간에 검사한다 (2026-12-04)

상태: 결정(사용자, 2026-12-04, "실행 시간 배타성 검사"). 구현 중.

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
   'Cannot change `h.xs` while it is borrowed ...'.
4. 단위는 주소 범위다. `h.a`를 빌린 채 `h.b`를 바꾸는 것은 된다(Swift의 속성 단위와 같다).

## 버린 안

- 정적 오류(전역 · `^` 자리를 스크립트를 부르는 호출에 빌려 넘기면 오류): 메서드 수신자(`node.find(k)`)와 `for`까지 막아야
  닫히는데, 그러면 `^` 객체의 메서드를 거의 못 부른다.
- `print` · `#[view]`만 정적 오류: `#[view]`가 연 길만 닫고 `&` · `for` · 수신자는 남는다. 사용자가 고를 우회도 없다
  (`^` 필드는 옮길 수 없다).
