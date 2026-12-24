# 인자 자리의 `[]T` · `Array[T]` · `[N]T` → `[&]T` (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, "A로 가자, Array와 [N]T도 포함해서", 메모리 누수 부분은 Fable 서브 에이전트 검토).

## 계기

Text 예제(`ciphers.cy`)에서 `[&]byte`를 받는 함수를 부를 때마다 `f(key.span())`이라고 써야 했다. 매뉴얼의 "Passing a
slice to a function" 표도 읽기 전용 매개변수로 `[&]T`를 권하면서 호출은 `f(nums.span())`으로 적었다. 권하는 형태가 가장
시끄러웠던 셈이다.

## 비교

- Rust: `&Vec<T>` → `&[T]`가 deref coercion으로 저절로 된다. 다만 호출자가 `&v`를 쓴다.
- Go: slice가 곧 뷰라 변환이 없다.
- Zig: `*[N]T` → `[]T`, `*const [N]T` → `[]const T`가 저절로 된다. `ArrayList`는 `.items`를 쓴다.
- Nim: `openArray[T]` 매개변수가 `seq`와 배열을 그대로 받는다. 가장 가까운 모델이다.
- Swift: `ArraySlice`는 명시적으로 만든다.

## 결정

A안을 골랐다. 매개변수가 `[&]T`이고 인자가 원소 타입이 같은 `[]T` · `Array[T]` · `[N]T`이면 인자의 `span()`을 부른
것으로 본다. 함수 인자 자리에서만 그렇게 하고, 대입 · 반환 · 필드 초기화 같은 다른 자리는 바꾸지 않는다.

- 변환한 인자는 borrow다. 그래서 같은 호출에 `&&xs`와 함께 넘기면 기존 borrow 검사가 오류를 낸다.
- 임시값(`f(load())`)은 호출이 끝날 때까지 산다. 그 span을 문장 뒤로 남기면 lifetime 오류다.
- `sink` 매개변수는 값을 가져가므로 변환하지 않는다.
- 제네릭 `[&]%T`는 원소 타입에서 `T`를 묶는다(`inferCtArgs`의 `.span_type`).
- `[N]T`에는 `span()`이 없어서 `fn (scope &Vector[]) span() -> scope [&]T`를 더했다.
- 오버로드에서는 span 변환이 마지막 수단이다. 정확 일치 패스와 변환 패스(span 없이)를 먼저 돌고, 그다음에 span 변환을
  허용한 패스를 돈다. 그래서 다음 호출은 전과 같다.
  - `xs += xs` · `xs.append(xs)`는 전처럼 `AsSpan[T]`로 원소를 복사한다. span이 먼저 잡히면 `&&xs` 옆에서 borrow 오류가
    난다.
  - `g([&]str, int)` / `g([]str, float)`가 있을 때 `g(xs, 1)`은 전처럼 `[]str` 판을 고른다.
- 오버로드의 이 제한은 그 호출의 직접 인자에만 걸린다(`Chunk.no_span_args`). 인자 안에 든 다른 호출은 제 규칙을 따른다.

## Fable 리뷰(2026-12-03)

사용자 요청으로 메모리 측면을 Fable 서브 에이전트가 따로 검토했다. 다음에서 누수 · 이중 해제 · 조기 해제는 없었다.

- 임시값: 호출 내내 살고 한 번 해제된다.
- 기각된 오버로드 후보의 되돌림
- `Array` · `[N]T` · 관리형 원소
- 전역 변수
- `!` · `?else` 경로

드러난 것과 처리는 다음과 같다.

1. `xs += xs`가 borrow 오류가 되는 회귀가 있었다. 위에 적은 대로 span 변환을 오버로드의 마지막 패스로 두어 고쳤다.
2. 오버로드 호출에서 옮길 수 없는 자리의 `NoCopy` 값을 넘기면(`h(self.arr, ...)`, `self.out.append(self.arr)`) 'Cannot
   copy `Array[str]`' 오류가 났다. 정확 일치 패스와 `AsSpan[T]` 같은 값 후보가 타입 검사 전에 복사를 시도했기 때문이다.
   이제 복사가 필요한 `NoCopy` 인자는 그 후보와 일치하지 않는 것으로 본다(`sema_move.ownCopiesNoCopy`).
   `self.out.append(self.arr)`은 0.5.7에서도 같은 오류였고, 이제 span 판으로 간다.
3. 선언 순서에 따라 오버로드 선택이 바뀌었고 모호성 오류도 났다. 1과 같은 수정으로 0.5.7의 선택과 같아졌다.
4. 제네릭 함수의 `scope` 반환이 인자의 lifetime을 잇지 않는 기존 구멍이 있었다. `keep(mk())`가 컴파일되고 실행 중 해제된
   메모리를 읽었다. 명시적으로 쓴 `keep(mk().span())`도 0.5.7에서 segfault였다. 이제 `matchGenericFuncRt`도 `scope`
   인자의 부모 지역 변수를 결과에 넘기므로 'Cannot assign to local `s` a value that has a shorter lifetime.'이 난다.
5. `f(if (c) ys else zs)`는 목표 타입이 분기로 내려가 변환되지 않는다(아래 한계).

## 하지 않은 것

- 대입 자리의 암묵 변환(`var s [&]int = xs`): lifetime이 문장을 넘으므로 borrow가 드러나야 한다.
- `PtrSpan[T]` 매개변수로의 변환.
- 표준 라이브러리 안의 `x.span()` 정리: 동작이 같아 그대로 둔다.
- 한계는 셋이다.
  - `f(if (c) ys else zs)`는 'Expected type `[&]str`, found `[]str`.'이다. 분기마다 `.span()`을 붙인다.
  - 지역 변수의 필드를 오버로드에 넘기면 전처럼 값 후보가 옮겨 간다(`out.append(b.arr)` 뒤 `b.arr`은 죽음).
  - `&&self`와 `self.arr`의 span을 한 호출에 넘기면 오류다. borrow 검사가 필드를 가리지 않기 때문이고, `.span()`을 써도
    같다.

## 구현

변환은 `src/sema_func.zig`의 `spanArg`가 한다. `resolveRtArg`의 `.standard` 분기(`fit_target and !target.sink`)와
`matchTemplateArg`의 추론 뒤(`!param.sink`)에서 부른다. `spanArg`는 인자의 `span` 메서드를 `semaCallFuncSymRec`으로 불러
결과를 인자로 쓴다. 이후의 `ownOrManageArg`와 borrow 검사는 명시적 `f(xs.span())`과 같은 경로를 탄다. 오버로드 패스는
`matchFuncSym`과 `checkAmbiguousCall`에 있다.

테스트는 `memory/span_arg.cy`, `memory/span_arg_ex_borrow_error.cy`, `memory/span_arg_temp_escape_error.cy`,
`memory/span_arg_generic_scope_error.cy`이다.
