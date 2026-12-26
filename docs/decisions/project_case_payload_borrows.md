# case payload를 빌린 채 case를 바꾸는 것 (2026-12-26)

상태: [결정] 아래 1 · 2 · 3을 고른다(2026-12-26). N-229 · N-230 · N-231(`docs/study/10-findings-register.md`)을 닫는다.
N-228(순서 바꾸기의 포함 규칙) 수정의 리뷰가 찾은 구멍들이다.

## 물음

borrow는 payload 안을 가리킬 수 있다. `switch xs[0]: case .f |&x|`의 `x`, `use(&xs[0].o.?.f)`의 인자가 그렇다. 그 자리에
다른 case가 들어오면 `x`는 다른 타입의 값을 읽는다. 함수 포인터 payload를 정수로 바꾸면 `x.*()`가 정수를 부른다.

지금 검사(정적 배타 검사 `sema_borrow.checkWriteAccess`, 실행 시간 표시 `@borrow_mark` · `@borrow_check`)는 관리형 값
(`isManaged`, 힙 메모리를 가진 값)에만 걸린다. 관리형 값을 바꾸면 옛 값이 해제되기 때문이다. 관리되지 않는 case 타입은
case를 바꿔도 해제되는 것이 없어 검사에서 빠졌다. 구멍은 셋이다.

- N-229: 관리되지 않는 case를 가진 slice 원소. 사본으로 쓰거나 순서를 바꾸면 type confusion.
- N-230: `[&]T`로 넘긴 slice의 원소. 피호출자가 원소를 빌린 채 사본으로 바꾸면 해제된 메모리를 읽는다(관리형 원소도).
- N-231: slice가 아닌 자리(지역 변수, 필드, `[N]T` 원소, `^H` 너머). `c := C.f(one); switch c: case .f |&x|: c = C.n(1)`.

첫 수정(`isBorrowMarked` = 관리형 또는 case를 가진 타입, 호출마다 span 버퍼 표시)은 재현을 막았지만 리뷰가 문제를 찾았다.

- 거짓 거부: `[]?int`의 `for xs |i, x|: xs[i] = v`가 컴파일 오류. `&` 수신자 메서드의 `self.xs[i] = v`(`[]?int`)도.
  `[&]?str`을 받은 함수가 자기 인자를 `reverse`하면 panic.
- 비용: 본문이 작은 `[&]str` 함수 호출이 Debug에서 2.4배(호출당 표시 하나), `[]?int` 원소 쓰기가 +33%.
- 남은 구멍: span으로 원소 쓰기(`cs[0] = v`), 중첩 slice의 바깥 칸, 다시 읽을 수 없는 경로(`f(xs[i + 0], ..)`),
  `scope` 메서드가 돌려준 span.

## 결정

### 1. 대상은 case가 바뀌면 메모리 안전이 깨지는 타입이다

`Type.holdsUnsafeCase`: 칸 안에(구조체 필드, `[N]T` · partial vector 원소로) case 타입(choice, 옵션, result, C union)을
가지고, 그 payload에 평범한 데이터가 아닌 값이 있는 타입이다. 평범한 데이터는 `int` · `float` · `raw` · `bool` ·
`enum` · `error` · `symbol`과 그것만 가진 구조체 · 벡터다. 함수 포인터, 포인터(`Ptr`), borrow, 안쪽 case 타입은
아니다.

- `?int` · `?float` · `!int` · `case a float; case n int`는 빠진다. case가 바뀌면 다른 숫자를 읽을 뿐 메모리를 넘지
  않는다. 사용자가 보기에는 틀린 값이지만, 이것까지 막으면 흔한 코드(`[]?int`의 인덱스 쓰기 루프)가 막힌다.
- 안쪽 case는 엉뚱한 비트가 안쪽 payload의 해석을 정한다. 보수적으로 막는다.
- `enum`은 `switch`가 태그를 견주기만 해서(VM에 점프 표가 없다) 엉뚱한 값도 메모리를 넘지 않는다. 처음에는 막았으나
  `[]?Enum`의 루프 쓰기가 거짓 거부돼 뺐다.
- `error` · `symbol`은 이름 표의 번호다. 이름 조회(`Heap.getSymbolName`, VM의 오류 이름)에 범위 검사를 넣어 엉뚱한
  번호도 '<invalid symbol>'로 읽는다. 처음에는 막았으나 std `io.Scanner`의 `&self` 메서드(`self.err = none`)가
  깨져 뺐다.
- 관리형 값은 지금처럼 따로 검사한다. 검사 조건은 `isManaged() or holdsUnsafeCase()`(`isBorrowMarked`)다.

### 2. span 원소는 빌리는 순간 표시한다(N-230)

호출마다 넘긴 slice의 버퍼 전체를 표시하지 않는다. 피호출자가 span 원소를 빌릴 때(`&cs[i]`, `t := &cs[0][0]`,
`switch cs[i]: case .s |&x|`) 그 원소를 표시한다. `&[]T` 매개변수(`cs.*[0]`)는 이미 이렇게 한다.

- 호출당 비용이 없다. 빌리지 않는 피호출자(대부분)는 아무것도 하지 않는다.
- 피호출자가 자기 span을 정렬 · 뒤집는 것은 그대로 된다. 표시는 빌린 원소에만 있다.
- 호출자 쪽 경로를 다시 읽을 필요가 없어서 다시 읽을 수 없는 경로와 중첩 slice가 함께 풀린다.
- `scope` 함수가 span 원소의 borrow를 돌려주면(`fn pick(scope cs [&]C) -> scope &C`) 받는 지역 변수나 호출이
  span의 원소를 표시한다. 문장이 만든 span(`cs[0..]`)의 원소를 지역 변수에 두는 것은 다시 읽을 길이 없어 컴파일
  오류다.
- span 지역 변수(`s := xs.span()`)는 원소를 표시하지 않는다. 원소 borrow는 빌리는 순간 표시되므로 span 자신의
  쓰기(`s.set(v)`)가 자기 표시에 걸리지 않게 한다. 원소 안의 span(`rs[0].span()`)은 그 원소를 바꾸면 버퍼가
  해제되므로 표시한다.
- span으로 원소 쓰기(`cs[0] = v`, `PtrSpan.set` · `init`)도 `isBorrowMarked` 원소면 검사한다. 공유 span(`[&]T`)으로
  그런 원소를 바꾸는 것은 관리형 원소처럼 컴파일 오류다.

### 3. slice가 아닌 자리도 같은 조건으로 검사한다(N-231)

지역 변수, 필드, `[N]T` 원소, `^H` 너머, 전역 변수의 대입에서 정적 배타 검사와 실행 시간 검사의 조건을
`isManaged()`에서 `isBorrowMarked()`로 넓힌다(`sema_assign.staticCaseCheck`, `sema_borrow.checkCaseWriteAccess`).
1로 대상이 좁아서 흔한 숫자 옵션 코드는 영향이 없다.

- 공유 borrow로 바꾸는 것(`&` 메서드의 `self.cb = none`)은 관리형 값처럼 컴파일 오류다. 깨지는 변경이다.
- slice나 표시되는 span의 원소 자리는 정적 배타 검사를 하지 않고 실행 시간 검사에 맡긴다. 원소 borrow는 빌리는
  순간 표시되므로, 값 캡처 루프 안의 `xs[i] = none`이 루프의 slice borrow 때문에 거부되지 않는다.
- 전역 변수: 지역 변수가 `&G`를 들면 표시하고(`keptAnchor`), `&&G`를 지역 변수에 두는 것은 관리형 전역처럼 막는다.
- borrow만 담는 옵션 · choice(`?&int`)는 정적 검사에서 뺀다. 빌림 검사기가 그런 지역 변수를 그것이 든 borrow로
  보기 때문이다. 칸 자체를 가리키는 `&w.?`와 `|&x|`는 남은 구멍이다(N-232).

### 그 밖

- 값 캡처 루프(`for xs |x|`)는 원소가 관리형일 때만 버퍼를 표시한다. 관리되지 않는 원소의 값 캡처는 사본이다. 원소
  쌍 지우기(`mir_elem`)가 기대는 표시는 관리형 원소의 것뿐이다.
- panic 문구의 'because the borrow would point to freed memory'는 관리되지 않는 case 변경에는 틀리다. 원소 타입이
  관리형이 아니면 'because the borrow would point to the payload of another case'로 나눈다.
- 'Cannot replace a managed value through a shared borrow'는 case 값에서 'Cannot replace a value that holds a case
  through a shared borrow'로 나온다.

## 결과

- 등록부 N-229 · N-230 · N-231을 닫고, 남은 구멍 N-232 · N-233 · N-234를 열어 두었다. master에도 있던 `[][]int`의
  `f(xs[0], xs)` 구멍과 `[]str`에서 깨져 있던 `set_last`를 함께 고쳤다.
- 관리형 원소의 `Span.set(o)`는 컴파일 오류로 남긴다. 열면 지역 `[N]T`의 span과 표시 없는 원소 borrow가 함께 살아서
  해제된 메모리를 읽는다(N-233).
- 리뷰 말뭉치(약 120개 재현)에서 터지는 것이 없다(N-232 제외). 호출당 비용은 없고, 피호출자가 span 원소를 빌리는
  루프는 빌릴 때마다 표시 비용이 든다.

## 버린 안

- 모든 case 타입을 대상으로(첫 수정): 거짓 거부와 비용이 컸다. 숫자 payload의 case 변경은 메모리 안전 문제가 아니다.
- 호출마다 span 버퍼 표시: 위 비용과 거짓 panic, 그리고 호출자 경로를 다시 읽어야 해서 남는 구멍.
- 이름 단위 정적 검사만으로: 사본(`ys := xs`)은 다른 이름이라 정적 검사가 보지 못한다. 실행 시간 표시가 필요하다.
