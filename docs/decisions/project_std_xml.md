# `xml`: XML 1.0 파싱 · 트리 · 경로 찾기 · 직렬화

2027-01-02. 계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 4.8. 사용자 결정: std에 내장.

## 비교

| | 모델 | 찾기 | DTD · 엔티티 | 이름공간 |
| --- | --- | --- | --- | --- |
| Python `xml.etree.ElementTree` | 요소 트리(`text` · `tail`), `iterparse` | XPath 일부(`tag`, `*`, `.//`, `..`, `[@a='v']`, `[n]`) | 내부 엔티티를 편다(폭탄 위험, `defusedxml` 권장) | `{uri}local`로 푼다 |
| Go `encoding/xml` | `Unmarshal`로 struct에, `Decoder.Token` 흐름 | 없음(struct 태그 경로 `a>b`) | 미리 정의된 다섯과 `Strict=false` 때 `Entity` 맵만 | URI로 푼다 |
| Rust `quick-xml` · `roxmltree` | 당겨 읽는 이벤트(0 복사), 읽기 전용 트리 | 없음(트리 순회) | DTD는 건너뛰고 엔티티는 직접 | 리졸버를 따로 둔다 |
| Nim `parsexml` · `xmltree` | 이벤트와 트리 | `findAll(tag)` | 다섯 개만 | 없음 |
| Node · Bun · Zig | 코어에 파서 없음(`fast-xml-parser` 등 패키지) | | | |

공통점: 트리 하나와 이벤트 흐름 하나를 두고, 찾기는 짧은 경로나 순회다. 안전한 쪽(Go, quick-xml)은 DTD의 엔티티를
펴지 않는다.

## 결정

1. 순수 Cyber(`xml.cy`, `toml` · `json`처럼). 라이브러리 모듈이라 격리 VM과 wasm에서도 된다.
2. 입구: `xml.parse(src[, opts][, &&diag]) -> ParseError!Element`(뿌리 요소), `xml.reader(src[, opts])` →
   `Reader.next() -> ParseError!?Event`(`start` · `end` · `text` · `comment`), `xml.encode(el[, opts]) -> str`.
   `Element{name, attrs, children, ns}`, `Node = element | text | comment`, `Attr{name, value}`.
3. 안전:
   - 내부 부분집합이 있는 `<!DOCTYPE x [ ... ]>`는 `error.Dtd`로 거절한다. 엔티티 선언을 읽지 않으니 엔티티 폭탄과
     XXE가 없다. 외부 식별자만 있는 DOCTYPE(plist, XHTML)은 건너뛰고 아무것도 가져오지 않는다.
   - 엔티티는 미리 정의된 다섯(`&lt;` `&gt;` `&amp;` `&quot;` `&apos;`)과 문자 참조만. 다른 이름은 `error.Syntax`.
   - 중첩은 `max_depth`(256)까지.
   - 인코딩은 UTF-8(BOM 허용). 선언의 `encoding`이 UTF-8 · US-ASCII가 아니거나 UTF-16 BOM이면 `error.Encoding`.
4. 잘 짜임(well-formed) 검사: 이름 규칙(ASCII 밖 문자는 이름 문자로 받는다), 맞는 끝 태그, 속성 중복 · 따옴표,
   속성 값의 `<`, 맨 `&`, 텍스트의 `]]>`, 뿌리 하나, 뿌리 밖 텍스트, 주석의 `--`, XML 1.0 문자 범위(제어 문자),
   선언은 맨 앞에서만, 묶이지 않은 이름공간 접두사. 줄 끝 `\r\n` · `\r`은 `\n`으로, 속성 값의 탭 · 줄 끝은 공백으로
   (명세의 정규화).
5. 공백만인 텍스트 노드는 기본으로 버린다(`ParseOptions.whitespace`로 남김). 데이터를 꺼내는 스크립트에 맞춘 기본값.
   주석도 기본으로 버린다(`comments`). CDATA는 텍스트가 되고 옆 텍스트와 합친다.
6. 이름공간: 요소 이름은 쓰인 그대로(`soap:Envelope`) 두고 `ns`에 푼 URI를 넣는다. 경로는 `{uri}local`로 URI를
   잡을 수 있다. 속성 이름은 쓰인 그대로.
7. 경로(`find` · `find_all`): ElementTree의 작은 부분집합. `/`로 나눈 단계, `*`, `//`(아래 어디든), `.`,
   `{uri}local`, 술어 `[@a]` · `[@a='v']` · `[n]`(1부터, 같은 부모 안 순서). 잘못된 경로는 panic(코드의 실수).
8. 직렬화: 텍스트의 `&` `<` `>`, 속성의 `&` `<` `"`와 탭 · 줄 끝을 이스케이프한다. `indent`를 주면 텍스트가 없는
   요소만 줄을 나눈다(섞인 내용은 그대로). `declaration`으로 `<?xml version="1.0" encoding="UTF-8"?>`. `--`를 담은
   주석과 잘못된 이름은 `error.Invalid`.
9. Fable 리뷰 반영(2027-01-02):
   - 형제 요소 · 속성 · 이름공간 선언 · 텍스트 조각 수에 제곱이던 것을 선형으로: 트리는 `append`로 더하고(`a[i].f +=`는
     배열을 통째로 복사한다), 속성 중복은 8개를 넘으면 `Map`, 이름공간은 접두사별 마지막 선언 색인 `Map`과 선언 스택,
     다음 태그까지의 텍스트 · CDATA · 버리는 주석 · PI는 `Reader`가 한 버퍼에 모아 한 이벤트로.
   - 공백 텍스트 규칙: `parse`는 요소가 닫힐 때 공백 아닌 텍스트가 없으면 공백 텍스트를 버린다(섞인 내용의 공백은
     남는다). `Reader`는 앞을 못 보므로 그 요소에 다른 텍스트가 앞서 온 적이 없을 때만 버린다.
   - `.//x`는 문서 순서(자식 다음 그 안). `{uri}*`, 술어 안 따옴표 · 공백. 위치 술어는 다른 술어를 지난 것 중에서 센다.
   - 줄 끝 정규화는 원문에만: `&#13;`은 `\r`로 남는다. 문자 참조는 40바이트까지(앞 0 허용).
   - XML 선언은 `version` · `encoding` · `standalone` 순서와 따옴표를 검사하고 버전은 1.x만. DOCTYPE 뒤 공백 · 이름,
     PI 이름 뒤 공백을 검사한다. U+FFFE · U+FFFF 거절. 이름공간: 같은 URI의 같은 로컬 속성, 예약 URI 묶기 거절.
   - ASCII만 담은 문서는 `ISO-8859-*` · `windows-125*` 같은 1바이트 인코딩 선언을 받는다(오래된 RSS).
   - `encode`: 이름은 `check_qname` 규칙과 UTF-8, `xmlns:p=""` · U+FFFE/FFFF는 `error.Invalid`, 들여쓰기는 텍스트가
     있는 요소 아래 어디에도 넣지 않는다.
   - 남김: `encode` · 경로 찾기는 재귀라 손으로 만든 아주 깊은 트리(수만 단계)는 스택을 넘칠 수 있다(`parse`는
     `max_depth`로 막힌다).
10. 뒤로 미룸: 파일 흐름 읽기, XPath 함수, 스키마 검증, struct에서 쓰기(`encode` of a struct).
11. struct로 풀기(2027-01-02): `decode(T, src)`와 `to(T, &el)`. Cyber에는 필드 태그가 없어 이름 규칙으로 간다.
    Go `encoding/xml`(태그 `,attr` · `,chardata` · `,innerxml` · `a>b`), Rust quick-xml serde(`@attr` · `$text` ·
    `$value`), Python xmltodict · Node fast-xml-parser(`@_attr` · `#text`, 타입 없음), .NET `XmlSerializer`를 봤다. Nim ·
    Zig std에는 없다. 규칙: 스칼라 필드(`str` · `bool` · 정수 · 실수 · enum)는 속성을 먼저, 없으면 첫 자식 요소의
    text. struct · `Element` 필드는 첫 자식 요소, 슬라이스는 그 이름의 자식 요소 전부. `_text`는 요소 자신의 text
    (`$text`처럼). 이름은 접두어를 뗀 local name으로, 필드의 `_`는 `-`와도 맞는다(XML 이름에 흔하다). 모르는
    속성 · 요소는 버린다(Go · quick-xml 기본과 같다, XML 문서는 보통 필요한 것보다 크다). 없는 필드는 기본값,
    optional은 `none`, 슬라이스는 빈 것, 그 밖은 `error.MissingField`. 숫자 · bool은 XML 공백을 떼고 읽고 bool은
    XML Schema의 `true` · `false` · `1` · `0`, 실수는 `INF` · `-INF` · `NaN`도. 오류는 toml과 같은 `ConvertError`
    (`Type` · `MissingField` · `Overflow`)이고 `Diag.path`가 `/shelf/book[2]/@id`처럼 XPath 꼴로 가리킨다. 경로는
    오류가 날 때만 되감으며 만든다. 루트 이름은 보지 않는다. `Map`과 choice는 안 받는다(컴파일 오류).
    리뷰: `xmlns` 선언은 필드가 아니다. private 필드가 있는 타입(`time.DateTime` 등)은 문서가 불변식을 깨므로
    컴파일 오류다. 빈 요소(`<year/>`)는 숫자 · bool · enum에서 없는 것으로 본다. i64를 넘는 자리수는 `Overflow`,
    `r64`는 부호 없이 읽는다. `_text`는 스칼라(의 optional)만.
