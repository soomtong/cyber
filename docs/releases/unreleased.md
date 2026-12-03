# 0.5.7 이후 변경 (미릴리스)

0.5.7(2026-12-02) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## `os.Dir.walk`

`os.Dir.walk()`가 구현되었다(전에는 `panic('TODO')`). `dir.walk()`는 `os.Walker`를 돌려주고, `while w.next()! |e|:`로 디렉터리
트리를 깊이 우선으로 돈다. 디렉터리를 먼저 내고 그 내용을 낸다. 한 디렉터리 안의 순서는 OS가 주는 대로다. 항목 `os.WalkEntry`는
`path`(walk 루트 기준 상대 경로, 구분자는 `/`, Windows는 `\`), `name`(기본 이름), `kind`(`FileKind`)를 가진다. 심볼릭 링크는
`.sym_link`로 내고 따라가지 않는다. Walker는 루트 디렉터리의 핸들을 따로 열어 원래 `Dir`를 빌리지 않는다. 열린 하위 디렉터리는
다 읽었을 때, 또는 Walker가 해제될 때 닫힌다. 루트 열기 실패와 닫힌 `Dir`(`error.InvalidArgument`)는 첫 `next()`의 오류로
나온다. 하위 디렉터리를 열지 못하면 그 항목을 건너뛰고 오류를 돌려주며, 다음 호출은 그 뒤 항목부터 이어진다. 디렉터리를 읽다
오류가 나면 그 디렉터리를 닫고 부모의 나머지로 이어진다. Windows에서 reparse point(심볼릭 링크, junction)는 디렉터리를
가리켜도 `Dir.iterator()`와 `walk()`에서 `.sym_link`로 나온다(전에는 `.directory`). 결정 `docs/decisions/project_os_walk.md`.

## `str.lower` · `str.upper`의 유니코드 매핑

깨지는 변경: `lower()` · `upper()`가 ASCII만이 아니라 유니코드 대소문자를 바꾼다. Python · Rust와 같은 전체 매핑이다:
`'NAÏVE Café'.lower()`는 `'naïve café'`(전에는 `'naÏve café'`), `'Straße'.upper()`는 `'STRASSE'`처럼 글자 수가 바뀔 수 있고,
낱말 끝의 `Σ`는 `ς`가 된다(`'ΟΔΟΣ'.lower()`는 `'οδος'`). 터키어 같은 언어별 매핑은 하지 않는다. UTF-8이 아닌 바이트는 그대로
둔다. 표는 UCD 18.0.0(regex와 같은 판)에서 만든다(`src/tools/gen_unicode_case.cy`). 결정 `docs/decisions/project_unicode_case.md`.
