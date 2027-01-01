# `http_server` 쿠키 · CSRF (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 3.10.

## 비교

| | 요청 쿠키 | 응답 쿠키 | 여러 `Set-Cookie` | CSRF |
| --- | --- | --- | --- | --- |
| Bun | `req.cookies`(`CookieMap`) | `cookies.set(name, value, opts)`, `Bun.Cookie` | `CookieMap`이 줄마다 | `Bun.CSRF.generate(secret)` · `verify(token, {secret, maxAge})`, 세션에 묶지 않음 |
| Go | `r.Cookie(name)` · `r.Cookies()` | `http.SetCookie(w, &Cookie{...})` | `Header`가 `map[string][]string` | 표준에 없음(`gorilla/csrf`, 1.25 `CrossOriginProtection`) |
| Python | `http.cookies.SimpleCookie` | 같음(`output()`) | 프레임워크 몫 | 표준에 없음(Django 미들웨어) |
| Node | 없음(`cookie` 패키지) | `res.setHeader('Set-Cookie', [...])` | 배열 | 없음(`csrf-csrf`) |
| Rust · Zig · Nim | 크레이트 · 없음 · 없음 | | | |

## 정한 것

1. 헤더는 맵 그대로 두고 `Response.cookies []Cookie`를 더했다. RFC 9110 5.3에서 값을 쉼표로 이을 수 없는 헤더는
   `Set-Cookie`뿐이라, 헤더 표현 전체를 목록으로 바꾸는 대신 그 하나만 따로 뺐다. 이제 `headers`의 `Set-Cookie`는
   핸들러 오류(500)다(깨지는 변경). 길은 하나만 둔다.
2. `Cookie`의 기본값은 `path: '/'`, `http_only: true`, `same_site: .lax`, `secure: false`다. 흔한 실수(스크립트가
   세션 쿠키를 읽음)를 막는 쪽을 기본으로 두었다. Bun · Go는 `httpOnly`가 꺼져 있다. `secure`는 로컬 개발(HTTP)을
   위해 끈다. `Expires`는 두지 않았다. 지금 브라우저는 모두 `Max-Age`를 따른다.
3. 잘못된 쿠키(이름이 토큰이 아님, 값에 공백 · `"` · `,` · `;` · `\` · 제어 문자, 경로 · 도메인에 `;`, 음수
   `max_age`, `secure` 없는 `same_site: .none`)는 Go처럼 조용히 고치지 않고 핸들러 오류다. 헤더 주입을 막는
   검사(`bad_response`)와 같은 자리에서 한다.
4. 요청 쿠키는 `req.cookie(name)`과 `req.cookies()`다. 이름이 겹치면 처음 것이다(브라우저가 경로가 긴 것을 먼저 보낸다).
   값의 큰따옴표는 벗긴다. 디코딩은 하지 않는다.
5. CSRF는 `csrf_token(secret, session)` · `csrf_verify(token, secret, session[, max_age])`다. 토큰은
   `<nonce>.<unix 초>.<HMAC-SHA256>`이고 서명은 `세션 길이:세션:nonce.초`를 덮는다. Bun과 달리 세션을 필수로 받는다.
   세션에 묶지 않은 토큰은 공격자가 자기 것을 얻어 남의 요청에 쓸 수 있다. 기본 유효 시간은 Bun과 같은 24시간이고,
   미래 시각은 60초까지 봐준다. 16바이트보다 짧은 비밀은 panic이다.
6. 리뷰에서 더한 것: 경로는 `/`로 시작하는 ASCII(`;`와 제어 문자 제외), 도메인은 호스트 이름(앞의 `.` 하나 허용)만
   받는다. `__Secure-`는 `secure`, `__Host-`는 `secure` · `path: '/'` · 도메인 없음을 요구한다(6265bis 4.1.3, 브라우저가
   조용히 버리는 것을 오류로 드러냄). `delete_cookie(name)`, 빈 `session` panic, 음수 시각 거절을 더했다. 토큰은
   `max_age` 안에서 다시 쓸 수 있다(무상태의 한계, 문서에 적음).
7. 클라이언트 `http.Response`의 여러 `Set-Cookie`는 이번에 다루지 않았다(결정 문서에만 남긴다).
