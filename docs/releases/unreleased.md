# 0.5.14 이후 변경 (미릴리스)

0.5.14(2026-12-23) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## trait 객체 span의 순회 검사 (findings N-43)

trait 메서드가 돌려준 span을 도는 중(`for d.items() |x|:`, `d ^Dyn[Fst]`)에 본문이 다른 참조로 객체를 바꾸면 해제된 메모리를 읽었다.
이제 구체 타입처럼 'Cannot change `h.xs` while a call or a loop up the stack borrows `d.items()`, which shares its memory: ...' panic이다.
본문이 `d`에 새 객체를 넣는 것은 되고, 루프는 처음 객체를 끝까지 돈다. `&Dyn[T]` 인자로 빌려준 자리(`f(&h.*)`)도 `&T` 인자처럼 호출 동안
검사한다.
