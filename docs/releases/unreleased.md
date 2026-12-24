# 0.5.15 이후 변경 (미릴리스)

0.5.15(2026-12-24) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 오류 문구

- 컴파일 오류, panic, 표준 모듈과 CLI의 오류 문구 670여 개를 다시 썼다. 첫 문장은 무엇이 잘못됐는지, 다음 문장은 어떻게 고치는지를
  말하고 마침표로 끝난다. 조건과 위치는 그대로다. 규칙은 `docs/writing-guide.md`의 오류 문구 절.
  - 이름만 있던 panic이 문장이 됐다: 'OutOfBounds' → 'Out of bounds.', 'InvalidArgument' → 'Invalid argument.',
    'MissingKey' → 'The map does not have this key.', 'Out of bounds index: 5' → 'The index 5 is out of bounds.'
  - 'Expected exclusive access. There is another active borrow to `a`.' → 'This needs exclusive access to `a`, but another borrow of
    it is alive.'
  - 'Missing return statement.' → 'A path through this function ends without a `return`. Return a value on every path.'
  - `Can not` · `can not`는 `cannot`으로, `got` · `Found`는 `found`로 통일했다.
  - 깨지는 변경: 오류 문구를 글자로 비교하는 도구 · 테스트는 고쳐야 한다. `error.OutOfBounds`, `error.InvalidArgument` 같은 오류 값과
    `os.Error`의 이름은 바뀌지 않았다.
