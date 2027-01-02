# 표준 모듈 `crypto` (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 4.4. 사용자가 `hash`를 넓히지 않고 `crypto`를 새로 두기로
정했다(계획 7절 3). `hash`는 digest · HMAC · PBKDF2 · `equal`로 그대로 두고, 비밀을 지키는 것(암호화 · 서명 ·
비밀번호 해시 · 키 유도)을 `crypto`에 모은다.

## 비교

| | AEAD 기본 | nonce | 서명 | 비밀번호 해시 | KDF |
| --- | --- | --- | --- | --- | --- |
| Node `crypto` | `createCipheriv('aes-256-gcm')` | 호출자가 준다 | `sign` · `verify`(Ed25519, ECDSA DER) | `scrypt`만, 문자열 꼴 없음 | `hkdf`, `pbkdf2` |
| Bun | Node 호환 | 호출자 | Node 호환 | `Bun.password.hash`(argon2id 기본, bcrypt), PHC | Node 호환 |
| Python | 표준에 없음(`cryptography`의 `AESGCM` · `ChaCha20Poly1305`) | 호출자 | `cryptography` | `hashlib.scrypt`(원시), `argon2-cffi` · `bcrypt` 패키지 | `cryptography`의 `HKDF` |
| Go | `crypto/cipher` GCM, `x/crypto/chacha20poly1305`(X 포함) | 호출자(`Seal(dst, nonce, ...)`) | `crypto/ed25519`, `crypto/ecdsa`(ASN.1과 raw) | `x/crypto/bcrypt` · `argon2` · `scrypt` | `crypto/hkdf` |
| Rust RustCrypto | `aead` 트레이트, `chacha20poly1305` · `aes-gcm` | 호출자(`generate_nonce`) | `ed25519-dalek`, `p256` | `argon2` · `password-hash`(PHC) | `hkdf` |
| libsodium | `crypto_secretbox_easy`(XSalsa20) · `crypto_aead_xchacha20poly1305` | 호출자, 무작위 권장 | `crypto_sign`(Ed25519) | `crypto_pwhash_str`(argon2id, PHC) | `crypto_kdf` |
| Zig `std.crypto` | `aead.*` | 호출자 | `sign.Ed25519`, `ecdsa` | `pwhash.argon2` · `bcrypt` · `scrypt`(PHC) | `kdf.hkdf` |

## 정한 것

1. 기본은 `seal(key, plain[, ad])` · `open(key, sealed[, ad])`다. XChaCha20-Poly1305에 무작위 nonce 24바이트를 앞에
   붙인다. 24바이트라 무작위로 뽑아도 겹칠 걱정이 없고(libsodium의 권장), 호출자가 nonce를 다루지 않는다.
   결과는 `nonce ‖ ciphertext ‖ tag` 한 덩어리다. 바뀐 값 · 다른 키 · 다른 `ad` · 짧은 값은 모두 `error.Auth` 하나다.
   무엇이 틀렸는지 나누면 공격자에게 정보를 준다.
2. `Cipher{xchacha20_poly1305, chacha20_poly1305, aes256_gcm}`를 받는 `seal` · `open`과, nonce를 직접 주는
   `encrypt` · `decrypt`를 둔다. 다른 시스템과 맞출 때 쓴다. 키는 모두 32바이트이고 길이가 틀리면 panic이다(프로그램
   오류). `new_key()`는 `random.secure_bytes(32)`다.
3. 서명은 `generate(alg)` · `key_pair(alg, secret)` · `pair.sign(msg)` · `verify(alg, public, msg, sig)`. 비밀 키는
   32바이트(Ed25519 seed, ECDSA 스칼라)로 저장한다. ECDSA 공개 키는 비압축 SEC1 65바이트, 서명은 `r ‖ s` 64바이트(JWS ·
   WebAuthn의 꼴)다. DER은 두지 않는다. `verify`는 읽을 수 없는 키 · 서명에도 오류가 아니라 `false`다.
   Zig의 `SecretKey.fromBytes`는 곡선 차수 이상의 스칼라를 받아들이므로 `key_pair`에서 정규형 · 0을 따로 막는다.
   Zig ECDSA는 RFC 6979의 HMAC-DRBG 입력에 noise 칸을 끼워 넣어서, 결정적이지만 RFC 6979의 서명 값과 다르다.
   시험은 RFC의 서명이 `verify`를 통과하는지로 본다. Ed25519는 RFC 8032 값과 같다.
   ECDSA는 가변이라(`s`를 `n - s`로 바꿔도 검증된다) `sign`은 낮은 `s`로 정규화하고(BIP 62, Go · libsecp256k1),
   `verify`는 JWS 호환을 위해 높은 `s`도 받는다. 문서에 서명 바이트를 id로 쓰지 말라고 적었다(리뷰).
   `sign`은 비밀 키에서 공개 키를 다시 만들어 `public`과 비교한다. 필드가 공개라 `alg`만 바꾼 쌍이 다른 알고리즘으로
   조용히 서명하던 것을 panic으로 막는다(리뷰). ECDSA `verify`는 65바이트 키만 받는다.
4. 비밀번호는 `password_hash(pw[, opts])` · `password_verify(stored, pw)`. 기본은 argon2id, 비용은 OWASP 최소치(19 MiB,
   2회, 1레인)다. bcrypt(crypt 꼴 `$2b$`)와 scrypt(PHC)를 `PasswordOptions.alg`로 고른다. bcrypt는 72바이트까지만 읽으므로
   더 긴 비밀번호는 만들 때 panic이고, 검증은 다른 시스템처럼 72바이트로 자른다.
5. 검증은 Zig의 `strVerify`를 쓰지 않고 직접 한다. Zig는 (a) 만든 해시를 `mem.eql`로 비교하고, (b) bcrypt는 `$2b$`만
   만들어 문자열 전체를 비교하므로 `$2a$` · `$2y$` 해시가 늘 틀리고, (c) 저장 문자열의 비용에 한도가 없다. 그래서 PHC는
   `phc_format.deserialize`로 읽고 `kdf`를 돌려 상수 시간으로 비교하고, bcrypt는 솔트를 읽어 `strHashWithSalt`로 다시
   만든 뒤 접두 4바이트를 빼고 상수 시간으로 비교한다. argon2는 버전 19만 받는다(버전 없는 문자열은 16이고 Zig가
   계산하지 않는다).
6. 비용 한도는 만들 때와 검증할 때가 같다: argon2 메모리 1 GiB · 32회 · 64레인 · `m·t ≤ 4 GiB`, bcrypt 2^4~2^16,
   scrypt는 `128·r·N ≤ 1 GiB` · `128·r·N·p ≤ 2 GiB` · r ≤ 32 · p ≤ 16. 넘는 저장 문자열은 `error.Format`이다. 처음
   한도(bcrypt 2^20, 곱 제한 없음)는 M 계열 Mac ReleaseSafe에서 bcrypt 48초 · scrypt 21초 · argon2 17초까지 갈 수
   있어서(리뷰) 곱으로 조였다. 지금 상한은 각각 약 3초다. 기본 비용은 argon2id 12 ms · bcrypt 46 ms · scrypt 159 ms.
   bcrypt 솔트의 마지막 문자에 남는 4비트는 다른 구현처럼 무시한다(Zig의 엄격한 base64가 거부하던 것, 리뷰).
7. `hkdf(alg, ikm, salt, info, length)`는 SHA-256 · 384 · 512만 받고 길이는 해시 길이의 255배까지다.
8. `hash`는 API를 바꾸지 않는다. 모듈 설명과 `pbkdf2` 문서가 새 비밀번호 저장에 `crypto.password_hash`를 가리키게만 했다.

## 남긴 것

- 비대칭 암호화 · 키 교환(X25519), 봉투 암호화, 스트리밍 AEAD. 필요가 보이면 더한다.
- ECDSA DER · PEM · JWK 변환. JWT 모듈이 생기면 그쪽에서 본다.
- 했다(2027-01-02): `password_key(pw, salt[, opts])`는 argon2id raw KDF로 32바이트 키(Go `argon2.IDKey`, libsodium
  `crypto_pwhash`, Rust `hash_password_into`; Node · Python은 scrypt · pbkdf2). 비용은 `PasswordOptions`와 같은 한도, salt는
  8바이트 이상(panic), `alg`은 `.argon2id`만. 같은 입력의 `password_hash`가 저장하는 해시와 같은 값이다(시험이 그것으로
  맞춘다). `needs_rehash(stored, opts)`는 PHP `password_needs_rehash`처럼 알고리즘이나 비용 하나라도 다르면 true(높아도),
  argon2i · argon2d와 `$2b$` 아닌 bcrypt도 true, 못 읽으면 `error.Format`. 비용을 Cyber에서 PHC 문자열로 읽는다.
