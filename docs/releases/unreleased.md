# 0.5.6 이후 변경 (미릴리스)

0.5.6(2026-12-01) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 연산자 메서드의 백틱 이름 호출

연산자 메서드를 이름으로 부르는 ``a.`<`(b)``가 파서 panic('Expected name. .raw_string_lit')으로 죽던 것을 고쳤다(F-247).
접근식 오른쪽의 백틱 이름을 메서드 이름으로 읽는다. 없는 이름은 다른 메서드처럼 'Can not find the symbol ...' 오류다.

## `type.of`는 식을 실행하지 않는다

`type.of(if (c) a else b)`가 `if` 식의 갈래를 실제로 실행하고 결과를 해제하지 않아 관리 값이 새던 것을 고쳤다(F-248).
`and` · `or` · 문자열 템플릿처럼 문장으로 낮춰지는 식도 같았다(`type.of(side() + (if (c) 1 else 2))`가 `side()`를 불렀다).
이제 `type.of`의 식은 검사만 하고 실행하지 않는다. 그 안의 `move`는 일어나지 않으므로 오류다: 'Cannot move `s` inside
`type.of`: its expression is only checked, never evaluated. Borrow it with `&s`, or leave out `move`.'

## `Map` · `HashMap`의 `==`는 항목을 비교한다

깨지는 변경: `Map` · `HashMap`의 `==`가 버퍼 포인터 비교(사실상 동일성)에서 항목 비교로 바뀌었다(사용자 결정, 2026-12-01).
키가 같고 각 키의 값이 `==`로 같으면 같다. 넣은 순서는 상관없다: `Map[str, int]{a=1, b=2} == {b=2, a=1}`이 `true`(전에는
`false`). struct 필드 · option 안의 map도 같다. `HashMap`은 한쪽의 키를 다른 쪽에서 자기 `EQ`로 찾는다. 값 타입에 `==`가
없으면 map을 비교하는 자리에서만 컴파일 오류다('`^Dyn[Shape]` has no `==` operator.'). Rust · Python · Nim과 같은 규칙이고,
0.5.3의 슬라이스 `==`(원소 비교)와 맞춘 것이다.


## 괄호로 감싼 안쪽 `if`도 합류한다

`else (if (c) a else b)`와 `else if (d) (if (c) a else b)`처럼 괄호로 감싼 안쪽 `if` 식이 `else if`와 같이 첫 갈래의 타입에
합류한다. 전에는 괄호 때문에 합류하지 않아, 첫 갈래가 `A!str`이고 안쪽 갈래가 리터럴이나 다른 집합이면 'Expected `B!str`, got
`A!str`.' 같은 오류였다.
