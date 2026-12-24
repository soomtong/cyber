# `E.cases()`: enum의 모든 case (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, "E.cases() 추가").

## 계기

매뉴얼을 보강하다 보니 enum의 모든 case를 도는 방법이 없었다. `#for type.info(E).!enum.cases |c|:`는 'Unsupported
compile-time statement. for_iter_stmt'였다. 컴파일 타임 `#for` 순회는 `switch` 안의 case에서만 되기 때문이다. 그래서
예제마다 `{Base.bin, .dec, .hex}`처럼 목록을 손으로 적었는데, 이렇게 하면 case를 더할 때 목록을 고치는 것을 잊는다.

## 비교

- Rust: 언어에 없다. `strum`의 `#[derive(EnumIter)]`와 `E::iter()`를 쓴다.
- Swift: `enum E: CaseIterable`이면 `E.allCases`(선언 순서의 배열)가 생긴다.
- Python: `list(E)`, `for e in E`. 이름으로는 `E['name']`.
- Zig: `std.enums.values(E)`(컴파일 타임 slice), `inline for (@typeInfo(E).@"enum".fields)`.
- Nim: `for e in E`(`low(E)..high(E)`), `items(E)`.
- Kotlin: `E.entries`(전엔 `values()`), 이름으로는 `valueOf`.

## 결정

1. `E.cases()`는 모든 case를 선언 순서로 담은 벡터 `[N]E`다. Swift `allCases` · Zig `values`와 같은 목록이고, 따로
   선언하지 않아도 모든 enum에 있다. 벡터라 `len` · `index` · `contains` 등 slice 읽기 메서드를 그대로 쓴다.
2. core의 `EnumFns[E]`가 그 함수들을 둔다. enum 타입에서 찾지 못한 이름은 `EnumFns[E]`에서 찾는다. error set 값이
   `error`의 메서드를 찾는 것과 같은 길이다. enum이 같은 이름을 선언하면 그것이 먼저다(`fn E :: cases()`).
3. 이름에서 case를 읽는 `E.from_name(s)`는 두지 않았다. case 이름은 코드의 이름이라 입력 형식과 다르기 쉽다(`bin` 대
   `binary`). 대신 `cases()`를 돌며 사용자 `name()`과 비교하는 꼴을 매뉴얼에 적었다.

## 이어서: `str(e)` (사용자 결정 2026-12-03, "보간과 같게")

`str(e)`는 보간 `'%{e}'`과 같은 `Weekday.monday`다. `type.name(T) + '.' + meta.enum_name(x)`로 만들고, `Display`를
구현한 enum은 `text()`가 먼저다. 전에는 'Can not convert `Weekday` to `str`.'이라 `Weekday.cases().join(' ')`이 컴파일
오류였다.

## 하지 않은 것

- `#for` 순회 문을 일반 본문에서 쓰기(`switch` 밖). `cases()`는 `#for 0..n`과 `#{meta.enum_values(E)[i]}`로 만들었다.
- 값에서 부르는 `x.cases()`, choice의 case 목록.


## 구현

`src/builtins/core.cy` `EnumFns`, `src/module.zig` `getResolvedSym2` 끝의 enum 분기, `c.sema.enum_fns_tmpl`에 있다.
테스트는 `types/enum_cases.cy`다.
