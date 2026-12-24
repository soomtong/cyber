# 문자열을 가진 const 구조체 · 고정 배열 (2026-11-27)

상태: 구현됨. Find Cost of Tile 예제가 `const Fields = []Field{...}`에서 'Expected eval eligible type'로 막힌 것이
계기다. 사용자에게 slice `const`의 이점과 단점을 설명하고 권고를 냈다. 권고는 slice `const`는 넣지 않고 `str`을 가진
고정 배열 `const [N]T`를 허용하며, slice `const`에는 안내 오류와 fix를 주는 것이다. 사용자: "전역에 고정되지 않은 버퍼를
두는 문제지? 권고 내용이 좋다. 권고를 준수하자. 해당 구문에 대한 린트 제공하나?", 이어서 "그래 진행해".

## 왜 슬라이스는 아닌가

`[]T`는 복사해도 크기가 바뀌기 전까지 버퍼를 공유한다(Go 꼴). 그래서 상수를 정적 버퍼 하나로 두면 `xs := Names` 뒤의
`xs[0] = ...`가 상수를 바꾼다. 반대로 쓸 때마다 복사하면 할당이 매번 생겨 상수의 이점이 사라진다. 읽기 전용 slice
타입(Rust `&'static [T]`, Zig `[]const T`)은 Cyber에 없다. 고정 배열은 값 의미라 이 문제가 없다.

## 비교

- Rust: `const`는 쓰는 자리마다 값을 넣는다. 공유하려면 `static`과 `&'static [T]`를 쓴다.
- Zig: comptime 배열과 `[]const T`를 쓴다.
- Nim: `const` seq는 쓸 때마다 복사된다.
- Python: 관례로 튜플 상수를 쓴다.

## 결정

1. 컴파일 타임 값으로 펼칠 수 있는 타입을 정한다(`Type.isConstExpandable`). 관리형이 아닌 값, `str`, 그리고 이것들로만
   된 구조체와 고정 배열이다. 사용자 `@copy`나 `NoCopy`가 있는 구조체는 뺀다. 쓰는 자리마다 새로 만든다는 뜻과 맞지 않기
   때문이다. `ensure_eval_eligible_type`과, 타입을 적은 `const`의 `isConstEligible`이 이 판정을 쓴다.
2. 문자열 리터럴(`EvalStr`)이 `str` 자리에 오면 컴파일 타임 힙의 `str`이 된다(`cte.evalFitTarget`). 펼칠 때는 다시
   문자열 리터럴 IR이 된다(`ct_inline.value`의 `bt.Str`). 구조체와 배열의 펼침은 원래부터 필드나 원소마다 재귀로 부른다.
3. 상수의 원소나 필드에 대입하면 오류다(`sema_assign.checkConstPart`). 왼쪽을 `[i]` · `.f`로 따라가 뿌리 이름이 상수면
   오류를 낸다. 전에는 펼친 임시 값만 바꿔 조용히 아무 일도 하지 않았다. `int` 배열에도 있던 결함이다.
4. slice `const`에는 전용 문구와 fix를 준다: 'A slice cannot be a constant, because its copies share one buffer. Use a
   fixed array `[2]str`, or `global` for a value that changes.' fix는 `[]`를 `[N]`으로 바꾼다(N은 리터럴의 원소 수).
   리터럴이 아니면 문구에 `[N]`으로 적고 fix는 주지 않는다. 1.0 전이라 경고 단계 없이 오류다. 전에도 오류였으므로 문구만
   바뀐다.
5. 상수나 그 일부를 `&&`로 빌려도 오류다(`sema_borrow.checkExBorrowConst`). `&&` 수신자 메서드 호출 `C.inc()`나 `&&C`
   인자가 그렇고, 대입과 같은 임시 값 문제다.
   - 문구는 'Cannot exclusively borrow the constant `C`. It is copied at each use; declare it with `global` to change
     it.'이고, 일부를 빌리면 'Cannot exclusively borrow a part of the constant `C`. ...'다.
   - 모듈이나 타입의 상수(`m.C` · `T.C`)와 상수 안 벡터의 원소(`C.v[0]`)도 같다.
   - 상수가 든 포인터를 거친 자리(`C.p.*`)는 복사본의 일부가 아니라서 허용된다.

## 하지 않은 것

- 읽기 전용 slice 타입과 정적 데이터는 쓰는 곳이 생기면 본다.
- `const E = .a`(열거 점 리터럴)는 'This compile-time expression is not supported: `dot_lit`.'로 막혀 있다. 이번 범위
  밖이다.
