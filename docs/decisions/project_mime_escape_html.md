# 표준 모듈 `mime` · `encoding.escape_html` (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 3.8.

## 비교

| | 확장자 → 타입 | HTML 이스케이프 |
| --- | --- | --- |
| Go | `mime.TypeByExtension`(텍스트에 `charset=utf-8`, 내장 표 + 시스템 표) | `html.EscapeString`(`&#39;` · `&#34;`) |
| Python | `mimetypes.guess_type`(시스템 표를 읽음, charset 없음) | `html.escape`(`&#x27;`, `quote=True` 기본) |
| Node | 없음(`mime-types` 패키지), `util.MIMEType`은 파싱만 | 없음 |
| Bun | `Bun.file(p).type`(charset 포함) | `Bun.escapeHTML`(`&#x27;`) |
| Rust | 없음(`mime_guess` 크레이트) | 없음(`html-escape` 크레이트) |
| Zig · Nim | 없음 · `mimetypes` 모듈 | 없음 · `xmltree.escape` |

## 정한 것

1. 자리는 새 모듈 `mime`(`from_path`, `from_ext`)이다. 계획 초안은 `http_server`였지만, 파일을 올리는 클라이언트도 같은
   표가 필요하다. 처음에는 `http.content_type`으로 두었는데, 리뷰에서 `http_server`가 `http`를 쓰지 않아 서버가 이 함수
   하나 때문에 클라이언트 모듈을 통째로 읽는 것(Debug에서 시작이 약 0.5초 늘었다)이 나왔다. 그래서 `path`만 쓰는 작은
   모듈로 옮겼다. Go(`mime`), Python · Nim(`mimetypes`)과 같은 배치이고, 나중에 `http_server`가 정적 파일 헬퍼에 쓸 수 있다.
2. 표는 코드 안의 `switch`로 약 90개 확장자다(웹 페이지 · 자산, 자막, 글꼴, 이미지, 오디오, 비디오, 스트리밍, 압축,
   데이터, 오피스).
   시스템 표(`/etc/mime.types`, 레지스트리)는 읽지 않는다. 기계마다 결과가 달라지지 않게 하려는 것이다(Go는 읽는다).
3. 텍스트 타입에는 `; charset=utf-8`을 붙여 그대로 헤더에 쓴다(Go, Bun과 같다). `application/json`에는 붙이지 않는다
   (RFC 8259에 charset 매개변수가 없다).
4. 확장자는 대소문자를 가리지 않고, 마지막 부분의 마지막 `.` 뒤다(`path.ext`). 모르거나 없으면
   `application/octet-stream`이다. `.ts`는 TypeScript와 MPEG-TS가 겹쳐 넣지 않았다. 경로를 받지 URL은 아니다. 쿼리와
   조각을 떼지 않는다(파일 이름에 `#`가 올 수 있다). 사용자 업로드를 보낼 때는 `nosniff`를 권한다고 문서에 적었다.
5. `escape_html`은 `encoding`에 둔다. `& < > " '`를 `&amp; &lt; &gt; &quot; &#39;`로 바꾼다(lodash `_.escape`와 같은
   출력, Go · Python · Bun은 같은 다섯 문자를 다른 엔티티로 쓴다). 바꿀 것이 없으면 받은 문자열을 그대로 돌려준다. 특수
   문자 사이는 구간째 복사한다. 리뷰에서 바이트마다 넣는 처음 구현이 10 MB에서 `replace`보다 9배 느렸다. ReleaseSafe로
   10 MB를 재면 특수 문자가 5바이트마다인 입력은 234 ms에서 157 ms, 보통 문장은 207 ms에서 76 ms가 됐다. 요소의 텍스트와 따옴표 친 속성값에만 안전하다고 문서에
   적었다(`<script>`, 따옴표 없는 속성, `javascript:` URL은 아니다). 되돌리는 `unescape_html`은 이름 있는 엔티티 표가
   커서 두지 않았다.
