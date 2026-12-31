# 협력 사이트용 패스키 실험

기존 사이트의 `navigator.credentials`나 브라우저 인증 창을 변경하지 않는다. 이 방식은 Vaulta 메시지 규약을 명시적으로 구현한 HTTPS 사이트에만 적용된다. 합성 테스트 전용이다.

1. 사이트는 최상위 문서에서만 메시지 리스너를 설치한다. 사용자는 Vaulta 팝업에서 등록 또는 로그인을 선택한다.
2. 확장은 활성 탭의 최상위 프레임에 격리된 스크립트를 주입하고, 같은 출처의 창에 `{type:"vaulta.passkey.v1",operation:"create"|"get"}`과 일회용 MessagePort를 보낸다. 사이트는 이벤트의 origin, source, 포트 수를 검사한다.
3. 사이트는 2.5초 안에 해당 포트로 WebAuthn의 publicKey 옵션 객체를 JSON 문자열로 보낸다. 크기 제한은 65,536자이며 이진 값은 패딩 없는 base64url이다. 확장은 실제 탭 URL로 출처를 정한다. 페이지가 보낸 출처, 승인 여부, 금고 항목 ID는 거부한다.
4. Mac 앱이 각 요청을 승인해야 한다. 로그인은 일치하는 계정이 하나일 때만 진행한다. 여러 계정이 있으면 사이트가 allowCredentials로 범위를 좁혀야 한다. 인증기 선택 힌트는 빈 배열만 허용하고 네이티브 요청에서는 생략한다. 필수 사용자 검증, 외장 인증기 지정, 직접 증명, PRF evalByCredential은 지원하지 않는다.
5. 확장은 탭과 문서, 요청 종류, 챌린지, 출처를 재검사한다. 최대 120초 이내에 같은 포트로 `{credential}` 또는 `{error:"NotAllowedError"}`를 돌려준다. 페이지 이동이나 종료로 포트가 사라질 수 있다. 사이트는 언제나 자체 시간 제한을 두고 서버에서 응답을 검증해야 한다. 승인 직후 페이지가 바뀌면 등록된 키는 금고에 남을 수 있다.

PRF eval을 요청한 사이트는 승인된 결과를 받는다. 포트는 같은 출처의 다른 스크립트를 신뢰하는 모델이다. 사이트는 결과를 로그나 DOM에 남기지 않아야 한다. 확장은 브라우저가 정책 조회를 제공할 때 publickey-credentials-create/get 차단을 검사한다. 정책 조회를 지원하지 않는 브라우저의 동등한 보호는 확인하지 못했다.

## 시험

`apps/extension`에서 npm run build 후 아래 명령을 실행한다.

```sh
node --import tsx --test tests/passkeys.test.ts
npm run e2e -- -g passkeys
```

`passkeys-rp.html`은 Playwright가 로컬 파일에서 제공하는 합성 RP다. 실제 서버 검증이나 로그인 기능은 없다. 브라우저 프레임 시험은 Chromium과 Firefox에서 실행한다. 빌드된 Chromium 확장 시험은 임시 복사본에 한해 합성 호스트 권한을 부여하고 네이티브 응답을 모의한다.

macOS에서 Rust 네이티브 호스트와 Swift 브리지를 빌드한 뒤 `npm run e2e:service -- -g "passkeys verify"`를 실행한다. 임시 Chromium 프로필의 확장과 Rust 네이티브 호스트, Swift에서 호출한 앱 서비스를 연결하고 테스트 프로세스가 승인한다. `passkeys-service.ts`는 로컬에서만 요청을 처리하고 SimpleWebAuthn으로 일회용 챌린지, 출처, RP ID, 등록 공개 키와 로그인 서명을 검증한다. 사용자 검증(UV)은 요구하지 않는다.

- 지원하지 않는 RS256을 첫 번째로 제시한 뒤 ES256과 EdDSA 순서를 바꿔 각각 등록하고 로그인한다.
- 암호화된 KDBX를 내보낸 뒤 원본에서 키를 영구 삭제하고 로그인이 거부되는지 확인한다. 새 프로세스가 내보낸 KDBX를 열면 무관한 도메인과 상위 도메인은 거부하고 등록한 RP에서 같은 공개 키로 다시 인증한다.
- `passkeys-service.html`은 두 PRF 결과가 서로 다르고 복원 전후에 각각 일치하는지 메모리에서만 비교한다. 서버로 전송하지 않는다. 고정 입력의 예상 결과는 `cargo test --locked -p vault-passkeys --test ceremony webauthn_prf_known_answers`로 별도 검사한다.

실제 도구 모음 클릭, 데스크톱 승인 창과 외부 RP 상호 운용성은 별도 검증이 필요하다.
