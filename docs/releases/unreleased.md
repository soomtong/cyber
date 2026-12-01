# 0.5.5 이후 변경 (미릴리스)

0.5.5(2026-12-01) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 람다의 빌림 반환 (건전성)

- 람다가 빌림을 반환해도 검사하지 않았다. `fn(n int) -> &int: return &n`이나 `fn(s []int) -> &int: return &s[0]`은
  람다 프레임 · 해제된 슬라이스를 가리켜 오답이나 해제된 메모리 값을 읽었다. 파라미터의 빌림을 정직하게 돌려줘도 함수 값 호출의
  결과가 인자에 묶이지 않아, 받은 빌림이 살아 있는 동안 원본에 `append`할 수 있었다.
- 호환성: 람다와 함수 타입은 빌림이나 빌림 컨테이너(`&T`, `?&T`, `!&T`, 빌림 멤버를 가진 struct)를 반환할 수 없다. 람다는
  'A lambda can not return a borrow (`&int`). Declare a named function with a `scope` parameter and a `scope` return type.'
  (반환 타입을 본문에서 추론한 `fn(n int) => &n`도 같다), 함수 타입 `fn(&int) -> &int`는 'A function type can not return a
  borrow. Only a named function with a `scope` parameter and a `scope` return type can.' 빌림을 돌려주려면 이름 있는 `scope`
  함수를 쓴다. 바깥에서 캡처한 빌림을 돌려주는 람다도 같은 오류다.
- 함수 타입에 쓴 `scope`(`fn(scope &int) -> scope &int`)는 조용히 버려졌다. 이제는 위 오류다.
- 오류 문구에서 `scope` 함수의 타입 이름이 `fn(scope &int) -> ) -> scope &int`로 깨지던 것을 고쳤다.
