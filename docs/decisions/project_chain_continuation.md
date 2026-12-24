# 다음 줄의 `.name`이 체인을 잇는다 (2026-12-06)

상태: 구현됨. 계기는 강연 자료의 코드를 master 빌드로 돌려 본 일이다(사용자: "이건 언어를 고치는 비용이 어느 정도인지
궁금하다. 가능하면 언어 스펙을 개선하는 게 좋다.").

`docs/docs.md`의 `retry` 예제가 정책을 한 줄에 메서드 하나씩 썼다.

```cy
policy := retry.exponential(time.millis(100))
    .cap(time.seconds(5))
```

이 코드는 'Unexpected indentation.'이었다. 줄을 넘기는 규칙은 두 경우만 허용했다. 줄이 연산자나 키워드로 끝날 때와, 괄호
안에서 `(` · 쉼표 · 연산자 뒤에 끊을 때다. 괄호로 감싸도(`(a\n    .cap(...))`) 'Expected `)`.'였다. 매뉴얼은 "괄호 안의
어떤 토큰이든 다음 줄로 넘길 수 있다"고 적었지만, 그 말은 사실이 아니었다.

## 결정

1. 문장보다 깊게 들여 쓴 줄이 `.name` · `.?` · `.*` · `.!name` · `?.name`으로 시작하면, 앞 줄 식의 후위 체인을 잇는다.
   빈 줄과 주석 줄은 건너뛴다. 각 줄 끝에 주석을 달 수 있다.
2. 이어진 줄은 줄 끝 바로 앞의 항에 붙는다. 한 줄로 쓴 것과 같다. `1 + s\n    .len()`은 `1 + s.len()`이다.
   Swift · Kotlin · JS도 같다.
3. 문장과 같은 깊이의 줄은 새 문장이다. 덜 들여 쓴 `.name` 줄은 오류이고, 문구가 규칙을 알려 준다: 'Unexpected
   indentation. A line that continues a chain with `.name` is indented deeper than the statement it continues.'
4. 깨지는 변경: 호출 안에서 줄 끝을 인자 구분으로 쓴 `f(.red\n    .green)`은 이제 `f(.red.green)`이다.
   줄 끝을 인자 구분으로 쓰는 일은 매뉴얼에 없었고, 저장소의 `.cy`에서 `.`으로 시작하는 줄은 0이었다.
5. 타입 자리(`type_spec` · 타입 인자 안)에서는 잇지 않는다.
   `switch`의 case 깊이도 경계다. case와 같은 깊이의 `.name` 줄은 앞 case에 붙지 않는다(`case_indent`).
6. 매뉴얼의 괄호 규칙을 실제 동작대로 고쳤다: 여는 괄호, 쉼표, 연산자 뒤에서 끊는다.

전에는 이 꼴이 모두 들여쓰기 오류였다. 그래서 1번은 오류였던 프로그램에만 뜻을 준다. 깨지는 것은 4번뿐이다.

## 비교

| 언어 | 다음 줄의 `.method()` |
| --- | --- |
| Swift, Kotlin | 이어진다 |
| JavaScript / TypeScript | 이어진다. ASI가 `.` 앞에는 세미콜론을 넣지 않는다 |
| Ruby | 1.9부터 이어진다 |
| Rust, C, Zig | 공백이 의미 없으니 이어진다 |
| Go | 이어지지 않는다. 세미콜론 자동 삽입 때문에 점을 앞 줄 끝에 둔다 |
| Python | 이어지지 않는다. 괄호나 `\`로 감싼다 |

Cyber는 들여쓰기로 블록을 정한다는 점에서 Python에 가깝다. 하지만 블록은 `:` 뒤에서만 열리고, `:` 없이 더 깊게 들여 쓴
줄은 원래 오류였다. 그래서 깊이 하나로 이어쓰기를 가려도 블록 규칙과 부딪히지 않는다.

## 구현

- `src/parser.zig`
  - `parseTightTermWithLeft`가 `new_line`에서 `chainContinuation`을 본다. `chainContinuation`은 빈 줄 · 들여쓰기 토큰을
    건너뛴다. 마지막 들여쓰기가 `cur_indent`보다 깊으며 체인 토큰이 붙어 있으면 그 자리로 간다.
  - `consumeRootEnd`가 체인처럼 생긴 줄에 위 문구를 낸다.
  - 주석은 토큰이 아니라서 따로 처리할 것이 없다.
- `exts/tree-sitter/src/scanner.c`: 같은 조건의 줄에서 NEWLINE · INDENT를 내지 않는다. 줄 끝은 extras로 읽힌다.
- `src/lsp/complete.zig`: `.`이 줄의 첫 글자면 receiver를 앞의 코드 줄 끝에서 찾는다(`chainReceiverEnd`).
- `cyber fmt`: 토큰을 다시 내보내는 방식이라 바꿀 것이 없다. 이어진 줄은 문장에 대한 들여쓰기를 지킨다.
- 테스트
  - `src/test/syntax/wrap_chain.cy`
  - `src/test/syntax/wrap_chain_indent_error.cy`
  - tree-sitter corpus의 "Chain continued on a deeper line"

## 리뷰(Fable)에서 고친 것

- 파일이 `.`으로 끝나면 `startsChainLine`이 토큰 배열 밖을 읽어 index out of bounds로 panic했다. CLI와 LSP 모두 그랬다.
  `chainTokenAt` 하나로 두 판정을 합치고 경계를 확인한다.
- `switch`에서 case와 같은 깊이의 `.name` 줄이 앞 case에 이어졌다. `parseSwitch`는 `cur_indent`를 case 깊이로 옮기지
  않는다. 옮기면 `parseElseStmt` · `parseForElse`의 깊이 비교가 case 깊이의 `else:`를 자기 것으로 볼 수 있다. 그래서
  `case_indent`를 따로 두었다.
- 탭 뒤에 공백을 섞은 이어쓰기 줄이 'Can not mix tabs and spaces' 검사를 건너뛰었다.
- LSP 멤버 완성이 이어 쓰는 줄에서 0건이었다.
- 문서: 덜 들여 쓴 줄의 오류 범위, 호출 인자의 줄 끝 구분을 바로잡았다.

## 하지 않은 것

- 연산자로 시작하는 줄(`a\n    + b`)은 잇지 않는다. `-` · `*` · `&`는 단항으로도 읽혀 뜻이 갈린다. 지금처럼 연산자를 앞
  줄 끝에 둔다.
- 괄호 안의 줄 끝을 모두 공백으로 보는 토크나이저 규칙은 넣지 않는다. 줄 끝을 인자 구분으로 쓰는 호출이 있어, 규칙을
  바꾸는 범위가 크다.
