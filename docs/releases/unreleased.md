# 0.5.0 이후 변경 (미릴리스)

0.5.0(2026-11-29) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## builtin 타입 이름의 함수, 배타 빌림 안의 infer 매개변수 (2026-11-29)

- 함수가 builtin 타입 이름이면(`fn float()`, `fn int(...)`) 그 모듈의 타입 자리(`-> float`, `[4]int`, `?float`)는 builtin 타입을
  가리키고 호출은 함수를 부른다. 전에는 `fn float() -> float`가 컴파일러를 죽였다(F-223). 다른 이름의 `fn foo() -> foo`는
  'Can not derive type from `foo`. Found `func`.' 오류. 매뉴얼 "Function declaration.".
- 결함 수정: 배타 빌림 안의 infer 매개변수(`fn f(xs &&[]%T)`)가 추론되지 않아 'Expected argument `Infer`, ...' 오류였다(F-224).
- 남은 한계(F-225): infer 자리만 다른 제네릭 오버로드 둘은 같은 시그니처 오류이고, `AsSpan[%T]`는 추론되지 않는다.
