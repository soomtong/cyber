# 함수 본문의 `const` (2026-12-04)

상태: 구현됨, 사용자 결정(2026-12-04, "둘 다 지원하는 걸로 진행해줘"). 사용자는 상수가 블록 밖에서 보인다면 최상위에
두는 편이 낫다고 했고, 그래서 블록 범위로 정했다.

## 계기

Classes 예제(`family_tree.cy`)에서 서수 표 `Ordinals`는 `ordinal()`만 읽는데도 최상위에 둬야 했다. Text 예제의 모음 표도
같았다. 함수 하나가 쓰는 표가 파일 머리로 올라가면 읽는 사람이 두 곳을 오가야 한다.

## 비교

- Rust: 함수 안의 `const` · `static`은 그 블록에서만 보인다. 컴파일 시간 값이고 지역 변수를 읽을 수 없다(E0435).
- Zig: 함수 안의 `const`는 런타임 값도 받지만, comptime으로 알 수 있으면 comptime이다. 블록 범위다.
- Nim: `const`는 블록 범위의 컴파일 시간 값이다.
- Go: 함수 안의 `const`는 블록 범위다.
- C: 지역 `static const`를 쓴다.

## 결정

Rust나 Nim처럼 블록 범위의 컴파일 시간 상수로 한다.

- 선언부터 블록 끝까지 보인다. 그 블록의 람다에서도 보이고, 템플릿 함수에서는 인스턴스마다 보인다.
- 컴파일 시간 값이라 타입 식(`[N]int`)과 다음 상수가 읽을 수 있다. 지역 변수와 매개변수는 읽지 못한다: 'The constant `K`
  is known at compile time, so it cannot read the local `n`. Declare it with `K := ...`.'
- 같은 이름의 최상위 상수는 그 블록에서만 가린다. 같은 블록에서 같은 이름을 두 번 선언하거나 지역 변수와 같은 이름을
  쓰면 오류다.
- 타입에 속한 상수(`const Shape.Max = 3`)는 최상위에만 둘 수 있다.

구현에서 상수는 숨은 이름(`K#N`)의 모듈 심볼이 된다(`sema_local.declareLocalConst`). 이름은 블록별 목록
`Chunk.local_consts`에서 찾는다. 다른 상수의 초기화식처럼 함수 밖에서 평가되는 식은 선언할 때 남긴 범위
스냅숏(`local_const_scope`)으로 찾는다(`sema_resolve.getResolvedName`). 컴파일 시간 함수 평가(`const A = answer()`)의
본문에서도 이런 상수를 쓸 수 있다(`cte.evalStmt`).
