# 표준 모듈 `semver` (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 3.4. 도구 버전을 확인하는 스크립트, 릴리스 태그 정렬, 범위에 맞는 최신
릴리스 고르기에 쓴다. Cyber만으로 썼다(`src/std/semver.cy`, Zig 바인딩 없음).

## 비교

| | 파싱 | 비교 | 범위 문법 | 프리릴리스와 범위 |
| --- | --- | --- | --- | --- |
| npm `semver` | 엄격(+`v` 접두) · loose 모드 | `compare`, `lt` 등 함수 | npm(`^ ~ x - ||`) | 같은 튜플의 프리릴리스를 적은 비교자가 있어야 |
| Bun | `Bun.semver.order` · `satisfies` | `order` -1/0/1 | npm | npm과 같다 |
| Rust `semver` | 엄격, `v` 거절 | `Ord`(build도 순서에 든다) | Cargo(`^`가 기본, `,`로 AND) | npm과 비슷 |
| Python `packaging` | PEP 440(SemVer 아님) | 연산자 | PEP 440(`~=`, `,`) | 기본 제외 |
| Nim `semver` | 엄격 | 연산자 | 없음 | 없음 |
| Zig `std.SemanticVersion` | 엄격 | `order` | 없음 | 없음 |
| Node | 없음(npm 패키지) | | | |

## 정한 것

1. 범위 문법은 npm이다. Bun과 같고, 스크립트가 만나는 범위(package.json, engines)가 거의 npm이다. Cargo의 `,`는 받지
   않는다.
2. 비교는 연산자 `<` `<=` `>` `>=` `==`를 열고, `order(a, b)`도 둔다. `sort(|a, b| a < b)`와 `max`가 바로 된다.
3. `==`는 precedence가 같으면 참이다. build를 무시한다(SemVer 10절, npm `eq`와 같다). Rust는 build까지 비교한다. 순서와
   같음이 어긋나지 않게 npm 쪽을 골랐다. build를 가르려면 필드를 비교한다.
4. 파싱은 엄격하다. 세 숫자가 모두 있어야 하고, 앞자리 0을 거절한다. 앞의 `v`와 둘레 공백만 봐준다(git 태그, `node
   --version`). loose 모드는 두지 않는다. 부분 버전은 범위에서 쓴다.
5. 프리릴리스 규칙은 npm의 기본(`includePrerelease: false`)이다. 켜는 옵션은 두지 않았다. 필요해지면 `Range`의 옵션으로 더한다.
6. 오류는 `semver.ParseError{Syntax}` 하나이고(`json` · `toml`과 같은 이름), 이유는 `parse(s, &&diag)` ·
   `parse_range(s, &&diag)`의 `Diag.msg`로 받는다. 위치(줄 · 열)는 뜻이 없어 두지 않았다.
10. 숫자 상한은 npm처럼 2^53-1이다. 범위를 풀 때 `+1`(`^1` → `<2.0.0-0`)이 넘치지 않는다. 리뷰에서 `int.max` 범위가
    overflow panic을 낸 것을 이렇게 막았다.
11. 와일드카드 뒤에는 와일드카드만 온다(`1.x.x`는 되고 `1.x.3`은 npm처럼 오류). npm이 느슨하게 받는 꼴(대문자 `V`,
    부분 버전의 build · pre, 연산자 뒤 `=` · `v` 반복)은 오류다. node-semver 7.8.6과 범위 197개 × 버전 42개를 차분
    비교했고, 남은 차이는 이 엄격함과 `^9007199254740991`(npm은 +1이 안전한 정수를 넘어 거절) 둘뿐이다.
7. `satisfies(Version, str) -> bool`은 잘못된 범위에 `false`를 준다(npm, Bun과 같다). 문자열 두 개를 받는 꼴은
   `!bool`이다. 버전 텍스트가 틀린 것은 대개 실수이기 때문이다.
8. `max_satisfying`은 Version 목록과 문자열 목록을 받는다. 문자열 쪽은 버전이 아닌 것(`latest`)을 건너뛴다.
9. `next_major` · `next_minor` · `next_patch`는 npm `inc`를 따른다. 프리릴리스 증가(`inc prerelease`)는 두지 않았다.

## 확인

- behavior 테스트 `modules/semver.cy`: 파싱과 오류 메시지, SemVer 11절 예의 순서, 정렬, `next_*`, node-semver 시험에서
  가져온 범위 참 · 거짓 벡터 약 80개, `Range`, `max_satisfying`, 범위 오류 메시지.
