# `type X const:`의 멤버: 조회는 alias처럼, 메서드는 생성 타입만 (2026-12-05)

상태: 결정(사용자, 2026-12-05, "생성 타입만 허용", "템플릿은 이번엔 오류로 막기"). 구현됨(F-272).

## 문제

`type Al const: return Foo`의 `Al`을 거친 접근이 경로마다 달랐다.

- 런타임의 `Al.make()`는 되었다. `sema_expr.symbol2`가 반환 타입으로 넘겨 주었기 때문이다.
- 컴파일 타임의 `const C = Al.seven()`, `#if`, 컴파일 타임 함수 안의 접근은 'Can not find the symbol `seven` in `Al`'
  오류였다. 이름 조회(`module.getResolvedSym2`)가 TypeConst 자신의 빈 모듈을 보았다.
- `meta.has_decl(Al, 'seven')`이 false였다.
- `fn (&Gen) m()`과 `fn Gen :: f()`는 오류 없이 TypeConst의 모듈에 들어갔다. 그 모듈은 아무도 보지 않아서 메서드가
  사라졌고, 나중에 'Can not find `m` in `Gen`'만 남았다.

`type Al2 = Foo`(alias)는 모든 경로에서 `Foo`였고, alias에 선언하면 'Cannot declare from type alias.'였다.

## 결정

1. 조회: const 이름은 본문이 돌려준 타입을 가리킨다. 런타임, 컴파일 타임, `has_decl`, 템플릿
   인스턴스(`Box[Foo].seven()`)가 모두 같다. `getResolvedSym2`가 TypeConst 부모를 풀어서 반환 타입의 심볼로 넘긴다.
2. 메서드 선언: 본문이 만든 타입(`meta.new_struct`, `TypeConst.owns_type`)에만 허용한다. 선언을 예약할 때는 아직 본문을
   돌리지 않으므로 TypeConst의 모듈에 예약해 둔다. 본문이 끝나면 `sema_type.move_type_const_members`가 생성 타입의
   모듈로 옮긴다. 이미 해석된 const에 나중에 선언하면(세션의 다음 eval) `ensureDeclNamePath`가 바로 생성 타입으로
   보낸다.
3. 기존 타입을 돌려주는 const에 선언하면 오류 '`m` cannot be declared for `Path`: the `const` body returns the existing
   type `UnixPath`. Declare it for `UnixPath`.'를 낸다.
4. `@deinit` · `@copy` · `@clone` · `@send`(`sema_resolve.late_decl_hooks`)를 선언하면 생성 타입이라도 오류다. 메서드는
   본문의 `meta.new_struct`가 타입 정보를 완성한 뒤에야 옮겨지므로, 이 훅들이 조용히 무시되었다(Fable 리뷰). 훅을
   받으려면 메서드를 옮긴 뒤에 타입 정보를 다시 계산해야 한다.
5. 소유 판정: 본문 평가 중에 만들어진 struct라도 이름이 아직 `Struct`(익명)인 것만 const가 소유한다.
   `type Al const: return Gen`이 `Gen`보다 먼저 풀리면 Gen의 struct가 Al의 평가 구간에 만들어진다. 그러나 그 struct는
   Gen이 이미 가져갔다.
6. 세션의 나중 선언(`lateDeclParent`)은 생성 타입을 late parent로 기록한다. TypeConst를 기록하면 실패한 eval의 선언이
   타입 모듈에 남아 해제된 함수를 불렀다.
7. `type X[T] const:` 템플릿에 선언하면 오류다. 인스턴스마다 펼쳐야 해서(variant func 경로) 나중 과제로 남긴다.

## 이유

- `type X const:`의 쓰임새는 둘이다. 하나는 컴파일 타임 값으로 기존 타입을 고르는 것이다. `type Path const:`가 시스템에
  따라 `WinPath`나 `UnixPath`를 돌려주는 경우다. 다른 하나는 데이터에서 타입을 만드는 것이다. `FlagNames` 목록에서
  `Flags` struct를 만드는 경우다.
- 고르는 경우에 메서드를 허용하면 `fn (&Path) is_abs()`가 시스템마다 다른 타입에 붙는다. 그러면 한 시스템에서만
  컴파일되고, 다른 코드가 쓰는 `UnixPath`도 바뀐다. 각 타입에 선언하는 것이 맞다.
- 만드는 경우에는 const 이름 말고 그 타입을 부를 길이 없다. `meta.new_struct`는 필드만 받으므로 메서드를 붙일 곳은
  이것뿐이다. Zig는 반환하는 `struct { ... }` 안에 fn을 쓴다.

예제는 docs.md "Type evaluation"(Path)과 "Inline type creation"(Flags)에 있다.

## 함께 고친 것

`Flags` 예제를 쓰다 드러난 컴파일 타임 평가의 빈틈이다.

- 상수 배열의 인덱싱(`FlagNames[i]`)
- `str` → `EvalStr`
- 같은 폭 `as[r64]`
- TypeConst 모듈 해제(누수)
