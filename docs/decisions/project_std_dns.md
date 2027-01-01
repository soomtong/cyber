# 표준 모듈 `dns` (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 4.5. `net.resolve`(getaddrinfo)가 주지 않는 레코드를 DNS 서버에 직접
묻는다. `net.udp_bind` · `net.connect` 위의 순수 Cyber 모듈이고(`coap`의 꼴), Windows의 서버 목록만 FFI다.

## 비교

| | 함수 | 결과 | 서버 | 잘림 | 없는 이름 / 레코드 없음 |
| --- | --- | --- | --- | --- | --- |
| Node `dns` | `resolveMx` · `resolveTxt` · `resolveSrv` · `resolveCname` · `resolveNs` · `reverse`, `resolve(name, rrtype)` | 객체 배열, TXT는 `string[][]` | c-ares, `/etc/resolv.conf`, `setServers` | TCP 재질의 | `ENOTFOUND` / `ENODATA` |
| Bun `dns` | Node 호환 | | | | |
| Go `net` | `LookupMX`(pref 정렬) · `LookupTXT`(문자열 이음) · `LookupSRV`(priority, weight 무작위) · `LookupCNAME` · `LookupNS` · `LookupAddr` | 끝 점 있는 이름 | 순수 Go 또는 cgo, resolv.conf, 없으면 127.0.0.1 · ::1 | TCP | 둘 다 `IsNotFound` |
| Python `dnspython` | `resolver.resolve(name, 'MX')` | rdata 객체 | resolv.conf · Windows 레지스트리 | TCP | `NXDOMAIN` / `NoAnswer` 예외 |
| Rust `hickory-resolver` | `mx_lookup` 등 | 타입별 반복자 | resolv.conf · Windows API | TCP | 오류 종류 |
| Zig std · Nim std | A · AAAA만(내부 용도) | | | | |

## 정한 것

1. 함수는 타입별로 `mx` · `txt` · `srv` · `cname` · `ns` · `a` · `aaaa` · `reverse`, 그리고 일반형 `query(name, type)`.
   `query`는 답 구역의 레코드를 모두 `Record{name, kind, code, ttl, value}`로 주고 `value`는 `dig`의 표기다. 그래서
   SOA · CAA · 모르는 타입(`\# len hex`, RFC 3597)도 볼 수 있다. 별칭이면 CNAME 레코드가 앞에 온다.
2. 이름은 끝 점 없이 준다(Node 꼴). 스크립트에서 이어 붙이기 쉽다. 점 · 역슬래시 · 인쇄 안 되는 바이트는 `dig`처럼
   `\.` · `\DDD`로 적는다.
3. `mx`는 pref, 다음 host 순. `srv`는 priority, 다음 weight 큰 순이다. RFC 2782의 weight 무작위 선택은 하지 않는다:
   같은 입력에 같은 순서가 나오고, 무작위가 필요하면 호출자가 한다. `txt`는 한 레코드의 문자열을 잇는다(Go). 나눈
   꼴은 `query(.txt)`에 있다.
4. 없는 이름(NXDOMAIN)은 `error.HostNotFound`(`net.resolve`와 같음), 레코드 없음(NODATA)은 빈 리스트 · `none`이다.
   스크립트에서 "없으면 빈 것"이 가장 흔한 처리라서다. NXDOMAIN은 권위 있는 답이므로 다음 서버로 넘기지 않는다.
   SERVFAIL · REFUSED · 읽을 수 없는 답 · 시간 초과는 다음 서버로 넘기고, `attempts` 바퀴 돈 뒤 마지막 오류를 준다.
5. 오류는 `type Error = os.Error || DnsError`(`coap` · `redis`의 꼴). `DnsError`는 `InvalidName` · `ServerFailure` ·
   `Refused`(모르는 RCODE 포함) · `BadResponse`.
6. 서버는 `/etc/resolv.conf`의 `nameserver` 줄, Windows는 `GetAdaptersAddresses`(IPv4 · IPv6). 동작 중
   (`IfOperStatusUp`)인 어댑터를 메트릭(켜진 패밀리 IPv4 · IPv6 중 낮은 값, `IP_ADAPTER_IPV4_ENABLED` ·
   `IPV6_ENABLED`로 가린다. WireGuard는 터널로 기본 경로를 보내는 패밀리에 0을 준다) 순으로, 같은 메트릭이면 게이트웨이가 있는
   어댑터를 먼저 읽는다. Go는 게이트웨이가 있는 어댑터만 읽는데, 그러면 게이트웨이 없이 경로만 두는 VPN
   (WireGuard, 서버를 어댑터에 두는 Tailscale)의 서버가 빠져 `GetNetworkParams` 때보다 나빠진다. 두 패밀리가 다 꺼진 어댑터, Loopback과, IPv6 서버를 정하지 않으면
   Windows가 넣는 `fec0::/10`(RFC 3879로 폐기된 site-local)은 뺀다. 같은 주소는 한 번만 두고, link-local 서버에는
   scope id(0이면 어댑터의 `Ipv6IfIndex`)를 zone으로 붙인다(`fe80::1%12`, Windows의 `net`은 번호를 읽는다). 없으면 127.0.0.1 · ::1(Go).
   `search` · `ndots` · `options`는 읽지 않는다: 이름은 늘 절대 이름이다. `Options.servers`는 주소만 받는다(이름을 풀려면
   DNS가 필요해서).
7. 보안:
   - 질의마다 OS가 고른 무작위 포트와 `random.secure_int`의 id를 쓴다. 다른 주소 · 포트 · id에서 온 데이터그램,
     질문이 다른 답은 버리고 시간 안에서 계속 기다린다. 위조 답은 포트와 id를 맞혀야 한다.
   - 압축 포인터는 자기보다 앞만 가리켜야 한다. 그래서 순환이 없고 따라가기가 끝난다. 이름은 전선 길이 255바이트,
     레이블은 63바이트까지. 모든 길이를 메시지 끝과 rdata 끝에 대어 본다. 이름을 담는 rdata는 이름이 rdata를 정확히
     채워야 한다.
   - 0x20 대소문자 섞기와 DNSSEC 검증은 하지 않는다. 답은 받은 서버를 믿는 만큼만 믿는다.
8. EDNS OPT로 UDP 1232바이트(DNS Flag Day 2020)를 알린다. FORMERR이면 OPT 없이 다시 묻는다. TC면 TCP로 다시 묻는다.
9. 리뷰에서 고친 것:
   - `::ffff:1.2.3.4`의 `reverse`는 `in-addr.arpa`로 간다(Go). 전에는 panic이었다.
   - 시스템 목록의 읽을 수 없는 줄(`10.0.0.1.55`, 주석 붙은 줄)은 건너뛴다. 명시한 `Options.servers`의 잘못은 오류로
     남긴다. link-local 서버는 zone을 지켜 `send_to` · `connect`에 넘기고, 답의 주소는 zone 없이 비교한다.
   - FORMERR 재질의의 답도 TC를 보고 TCP로 간다. TCP 답의 TC는 `BadResponse`다.
   - 한 서버에 UDP · 재질의 · TCP 연결 · TCP 읽기가 deadline 하나를 나눈다. 전에는 TCP 읽기가 바이트마다 timeout을
     새로 받아, 느리게 한 바이트씩 보내는 서버가 질의를 오래 붙잡을 수 있었다.
   - 모든 서버가 실패하면 서버가 답한 오류(SERVFAIL · REFUSED · 읽을 수 없는 답)를 시간 초과 · 네트워크 오류보다
     앞세운다.
   - `query(name, code int)`로 모르는 타입(HTTPS 65, TLSA 52 등)도 묻는다.
   - 포인터는 헤더(12바이트 앞)를 가리킬 수 없다. opcode가 0이 아닌 답은 버린다. 최상위 비트가 선 TTL은 0(RFC 2181
     8). CAA tag는 영숫자만.
10. 이름은 출력 가능한 ASCII만 받는다. IDNA(punycode) 변환은 하지 않으므로 다른 글자의 이름은 `xn--` 꼴로 줘야 한다.

## 남긴 것

- IDNA 변환, `search` 도메인, DNSSEC, DoH · DoT, 캐시.

## Windows에서 확인

2027-01-01 Windows 11 PC. 처음의 `GetNetworkParams`는 IPv4 서버(192.168.219.1)만 주고 그 PC의 IPv6 서버 둘은 빠졌다.
`GetAdaptersAddresses`로 바꾼 뒤 `servers()`가 `Get-DnsClientServerAddress`와 같은 `2001:270::3:1`, `2001:270::4:1`,
`192.168.219.1`을 준다(같은 주소 두 번과 Loopback의 `fec0:0:0:ffff::1`-`3`은 빠진다). 구조체 오프셋은 `zig cc`로
`<iphlpapi.h>`의 `offsetof`와 맞췄다(`FirstGatewayAddress` 208, `Ipv6Metric` 220, 읽는 앞부분 224바이트). VPN이 없는
PC라 메트릭 순서는 합성한 어댑터 목록으로만 확인했다. `mx` · `txt` · `reverse` ·
`srv` · `cname` · `ns` · `aaaa` · TCP · IPv6 서버 지정 · `error.HostNotFound`, 그리고 `fe80::1%9` 서버 지정(시간 초과)이
맞게 나온다.
