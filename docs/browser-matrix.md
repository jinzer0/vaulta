# Phase 3 · 브라우저별 확장 검증

2026-12-31에 macOS 27.0 (26A425, arm64), Node 24.24.0, Vaulta 0.1.0 개발 빌드로 시험했다. 서명된 다섯 브라우저에서 확장과 제품 네이티브 호스트, Swift 서비스를 연결해 로그인·저장·OTP를 검증했다. 각 시험은 합성 데이터와 일회용 프로필을 사용했다.

| 서명된 브라우저 | 합성 호스트 | 제품 호스트 + Swift 서비스 | 실행 경로와 제약 |
| --- | --- | --- | --- |
| Firefox 162.0.2 | 통과 | 통과 | WebDriver BiDi로 임시 부가 기능을 설치하고 `vaulta@vaulta.local`을 확인했다. 시스템 접근 권한을 추가하지 않았다. |
| Microsoft Edge 159.0.4402.72 | 통과 | 통과 | Playwright에서 개발용 확장을 로드하고 서비스 워커를 확인했다. |
| Vivaldi 8.3.4191.69 | 통과 | 통과 | 루프백 DevTools 연결로 첫 탭의 시험 페이지를 제공했다. 합성 시험은 동시 실행 중 한 차례 시작에 실패했고 단독 재실행에서 통과했다. |
| Brave 159.1.101.68 | 통과 | 통과 | macOS의 Chrome 공유 경로에 동의해 등록했다. 이전의 Brave 전용 경로에서는 페어링이 실패했다. |
| Google Chrome 159.0.8154.113 | 통과 | 통과 | Playwright의 브라우저 세션에서 [개발용 확장 로드](../tests/browser-matrix/chrome.mjs) 후 ID를 확인했다. 별도 [폼 시험](../apps/extension/tests/forms.spec.ts)도 13개 통과했다. |

## 제품 호스트와 KDBX 재열기

[실행기](../scripts/browser-matrix.mjs)의 `--service` 모드는 임시 홈에 [설치 스크립트](../scripts/install-native.sh)로 `local.vaulta.connector`를 등록하고 상태를 확인한다. 브라우저가 직접 실행한 [제품 native-host](../crates/native-host/src/main.rs)는 IPC로 앱의 VaultService와 통신한다. [Swift 시험 프로세스](../apps/extension/tests/ServiceFixture.swift)가 앱의 UniFFI 바인딩으로 합성 금고를 만들고, 페어링할 확장 ID와 각 요청의 작업·사이트·확장 ID를 확인해 승인 또는 거부한다. SwiftUI 승인창은 사용하지 않는다.

[팝업 시험](../tests/browser-matrix/service-driver.js)과 [서비스 제어 코드](../tests/browser-matrix/service.mjs)가 다음 순서로 검증한다.

1. 페어링과 검색을 승인하고 기존 계정의 사용자명·암호를 대조한다. OTP 입력란에 여섯 자리 숫자가 채워지는지 확인한다.
2. 가입 폼에 생성한 24자 암호가 두 칸에 동일하게 들어가는지 확인한다. 팝업에서 한 번 취소하고 서비스에서 한 번 거부한 뒤 다시 요청해 저장한다.
3. 서비스를 종료하고 별도 프로세스에서 같은 KDBX를 다시 연다. 팝업이 연결 불가로 바뀌고 계정이 사라지는지 확인한다. 연결 해제와 재페어링 후 기존 계정과 신규 계정 두 개를 확인하고 신규 계정의 암호를 대조한다.
4. 변경 폼에서 현재 암호를 유지한 채 다른 암호를 생성해 저장한다. 서비스를 다시 시작하고 재페어링한 뒤 변경한 값이 채워지는지 확인한다.
5. 다음 로그인 채우기 승인 도중 금고를 잠근다. 입력란은 비어 있고 팝업에서 계정이 사라져야 한다. 연결을 해제하고 승인 대기열이 비었는지 확인한다.

[Brave 소스](https://github.com/brave/brave-core/blob/v1.101.68/app/brave_main_delegate.cc#L130-L151)에서 macOS 사용자용 네이티브 호스트 경로를 `Google/Chrome/NativeMessagingHosts`로 정한다. 시험용 홈에서만 `scripts/install-native.sh brave install --share-with-chrome`으로 등록하고 같은 옵션으로 상태 확인과 제거를 수행한다. 기존 Chrome 소유 등록은 Brave 제거 시 보존한다.

[정식 Chrome은 137부터 기존 로드 플래그를 지원하지 않는다](https://groups.google.com/a/chromium.org/g/chromium-extensions/c/1-g8EFx2BBY). 자동 시험은 별도 프로필에서 Playwright가 연결한 브라우저 세션에 `Extensions.loadUnpacked`를 요청한다. 수동으로 시험할 때는 [Chrome의 개발자 모드에서 폴더를 로드](https://developer.chrome.com/docs/extensions/get-started/tutorial/hello-world)한다.

## 공증 앱의 실제 승인창

설치된 Firefox 162.0.2의 일회용 헤드리스 프로필에서 커밋 `5bf2c35`의 개발용 확장을 실행했다. 시험은 팝업을 탭에 열고 합성 HTTPS 사이트에만 자동화용 권한을 부여했다. Firefox가 실행한 공증 빌드 10의 번들 `native-host`가 같은 빌드의 실제 앱과 연결됐다. 시험 코드는 AppKit 승인창에서 프로세스 ID를 서명된 호스트 경로와 맞춰 보고, 확장 ID·작업·사이트와 로그인 채우기의 사용자명·비밀번호 범위를 대조한 뒤 승인 또는 거부를 눌렀다.

채우기를 거부하면 합성 입력란이 비어 있었다. 다시 요청해 승인하자 두 필드가 채워졌다. 생성한 24자 암호를 가입 양식에 넣고 저장을 거부했을 때는 KDBX 해시가 유지됐다. 다시 요청해 저장을 승인한 뒤 앱에서 금고를 잠갔다. 기존 팝업은 비어 있는 입력란에 값을 전달하지 않았다. 같은 파일을 다시 열고 새 페어링을 승인하자 Firefox가 저장한 합성 값 두 개를 다시 채웠다. 시험용 호스트 등록을 제거하고 앱의 서명을 재검사했다.

앱과 번들 호스트의 IPv4·IPv6 송신을 시험 프로세스에서 차단해 같은 승인·채우기·저장·재열기 시험을 통과했다. Firefox와 시험 드라이버는 루프백으로 연결됐다. Firefox까지 같은 상위 프로세스 샌드박스에 넣은 경우에는 합성 페이지가 열리기 전에 탭이 종료됐다. [공증 후보 검증](verification-results.md)

정식 Chrome 159.0.8154.113의 일회용 프로필에서도 같은 확장과 공증 빌드 10을 시험했다. 매니페스트에 사이트 권한을 추가하지 않고 `Extensions.triggerAction`으로 실제 툴바 팝업을 열었다. 앱에서 채우기를 거부하면 입력란이 비어 있었고, 같은 이름으로 표시된 두 합성 계정 중 두 번째를 선택해 승인하면 해당 계정 값이 채워졌다. Chrome 웹 스토어 서명본 설치는 별도 검증 항목이다.

공증 빌드 11과 커밋 `7698610`의 확장을 정식 Firefox 162.0.2에서 다시 연결했다. 일회용 헤드리스 프로필에서 확장 팝업을 탭으로 열고 승인 대기 중 닫았다. 호스트 종료, 화면의 AppKit 승인창 닫힘, 입력란과 금고 파일 보존을 확인했다. 새 팝업에서 승인한 채우기도 통과했다. 정식 툴바 팝업에서 직접 승인하는 동작은 별도 검증 항목이다. [공증 빌드 11 기록](verification-results.md#공증-빌드-11과-확장-제출-zip)

정식 Chrome의 툴바 팝업에서도 공증 빌드 11의 번들 호스트와 Release 라이브러리를 사용한 Swift 시험 서비스로 같은 확장의 로그인·저장·재열기·잠금을 실행했다. 실제 브라우저가 연 팝업에서 입력을 확인했고 승인은 합성 시험 서비스가 처리했다.

정식 Chrome 159.0.8154.113의 별도 일회용 프로필 두 개에서 공증 빌드 11의 실제 앱과 번들 호스트를 다시 연결했다. `Extensions.triggerAction`으로 실제 툴바 팝업을 열고 보이는 AppKit 승인창의 버튼을 마우스 이벤트로 눌렀다. 대기 중 팝업을 닫으면 승인창이 닫히고 입력란과 금고가 유지됐다. 팝업을 다시 열어 승인하면 선택한 합성 값이 채워졌다. 두 번째 프로필에서 채우기를 거부해 입력란이 비어 있음을 확인하고 다른 계정을 승인해 선택한 값만 채웠다. 금고 해시가 그대로였고 시험용 호스트 등록을 제거했다. 사용한 확장은 시험 드라이버를 추가한 개발용 사본이며 스토어 서명본의 설치·업데이트·원복은 별도 검증 항목이다.

공증 빌드 11과 정식 Chrome의 동일한 실제 승인 경로로 가입과 비밀번호 변경도 확인했다. 신규 저장 승인 대기 중 팝업 종료와 승인창 거부에서는 금고가 그대로였다. 신규 저장과 변경 승인 후 같은 금고를 각각 다시 열었으며 재페어링 뒤 각 단계에서 생성한 값이 입력됐다. 기존 두 계정의 보존은 별도 Release 서비스 재열기로 확인했다. [상세 검증](verification-results.md#공증-빌드-11과-확장-제출-zip)

Firefox 162.0.2의 실제 탐색 툴바로 공증 빌드 11을 추가 시험했다. 일회용 프로필에서 Gecko가 `POPUP`으로 보고한 실제 팝업을 확인했다. 자동 닫힘 기본값에서는 페어링이 승인되기 전에 호스트가 끝나고 승인창이 닫혔다. 격리 프로필에서 자동 닫힘만 끈 대조 시험에서는 팝업 닫기 시 승인과 호스트 종료, 거부 시 빈 입력란, 승인 시 정확한 합성 값 채우기를 확인했다. 금고 해시는 유지됐다. 빌드 12에서 이 문제를 수정해 같은 툴바와 실제 승인창에서 기본값 페어링, 팝업 종료 취소, 채우기 거부와 승인을 통과했다. [빌드 11 기록](verification-results.md#공증-빌드-11과-확장-제출-zip) · [빌드 12 재시험](verification-results.md#공증-빌드-12와-firefox-기본-설정)

빌드 12의 후속 시험에서는 팝업 자동 닫힘 설정을 따로 지정하지 않은 새 프로필에서 페어링과 채우기를 각각 취소·거부·승인했다. 페어링 중 팝업을 닫으면 네이티브 호스트와 승인창이 종료됐고, 거부하면 새 페어링 승인 전까지 연결되지 않았다. [Firefox 기본값 결과](verification-results.md#공증-빌드-12와-firefox-기본-설정)

같은 Firefox의 일회용 헤드리스 프로필에서 최신 Firefox 제출 ZIP, 공증 빌드 12의 서명 호스트와 Release VaultService를 연결했다. 카드·신원·주소의 선택한 필드만 새 값으로 채웠고 다른 필드는 유지했다. 세 종류 모두 두 입력란에 같은 대상 이름이 있으면 요청을 중단했다. 시험은 팝업을 비활성 탭에 열었고 Swift 시험 서비스가 승인 범위를 확인했다. [배포 후보 검증](verification-results.md#공증-빌드-12의-배포-등록과-cli-첨부-복원)

공증 빌드 12와 정식 Chrome 159.0.8154.113을 일회용 프로필에서 다시 시험했다. Chrome이 실제로 연 툴바 팝업에서 대기 중 채우기를 취소했고, 팝업 컨텍스트와 해당 호스트의 종료를 따로 관측했다. 실제 앱의 승인창에서 채우기를 거부하면 입력란이 비어 있었고, 새로 허용한 선택 계정만 채워졌다. 개발용 사본으로 확인했으며 스토어 서명본 시험은 남아 있다. [빌드 12 결과](verification-results.md#공증-빌드-12와-firefox-기본-설정)

## 합성 호스트 시험과 공통 한계

기본 모드의 [시험 드라이버](../tests/browser-matrix/driver.js)는 임의 이름의 [합성 stdio 호스트](../tests/browser-matrix/native.cjs)를 사용한다. 로그인과 분리된 사용자명·암호 필드, 가입·변경 저장 요청과 업데이트 버전, 단일·분할 OTP를 대조한다. 만료 응답, 호스트 중단, 잠금 시 입력란이 비어 있는지와 연결 해제도 확인한다. Brave에서는 Chrome 경로를 사용한다.

두 모드 모두 새 홈과 프로필에 개발용 확장을 복사하고 [시험 코드](../tests/browser-matrix/popup.js)로 React 팝업의 버튼을 누른다. 브라우저 자동화가 시험 페이지를 직접 제공하며 공개 사이트로 자격증명을 보내지 않는다. Chromium 계열의 허용 ID는 `nogghgfkkepcmjpkgckkhjnofnnknmpg`다. 종료 시 임시 프로필과 금고를 삭제한다.

- Chrome·Edge·Brave에서는 `Extensions.triggerAction`으로 실제 팝업을 열고 브라우저가 부여한 `activeTab` 권한으로 동작을 확인했다. 확장 매니페스트에 사이트 권한을 추가하지 않았다.
- Firefox·Vivaldi에서는 팝업을 비활성 탭에 열었다. 시험 복사본에만 `https://shop.example.org/*`(제품) 또는 `https://shop.test/*`(합성) 권한을 추가했다.
- [별도 Chromium 시험](../apps/extension/tests/browser-actions.spec.ts)에서는 다른 출처로 이동한 뒤 임시 권한이 사라지는지, 키보드로 두 번째 계정을 선택해 채울 수 있는지 확인했다. 문맥 메뉴는 등록한 처리기를 직접 호출했다.

설치본 시험은 같은 문서에서 폼을 교체한다. 실제 페이지 이동 후의 계정 선택 유지, 물리적인 툴바 클릭·단축키·문맥 메뉴, 비공개 모드, 기본 저장 관리자와의 충돌, 네트워크 차단 환경과 배포용 확장 설치는 브라우저별로 별도 확인해야 한다.

## Firefox 설치 시 데이터 고지

Firefox 매니페스트는 승인된 HTTPS 사이트 출처, 로그인 정보, 패스키 등록 시 사이트가 제공한 계정 표시 이름이 로컬 Vaulta 앱에 전달되는 경로를 고지한다. Mozilla의 분류에 따라 `browsingActivity`, `authenticationInfo`, `personallyIdentifyingInfo`를 명시한다. 카드와 주소 채우기는 브라우저가 필드 이름을 요청하고 Vaulta가 해당 값을 반환한다. [Mozilla 데이터 분류](https://extensionworkshop.com/documentation/develop/firefox-builtin-data-consent/) · [네이티브 메시징에 적용되는 정책](https://extensionworkshop.com/documentation/publish/add-on-policies/#data-collection-and-transmission-disclosure-and-control)

시험용 Firefox 162.0.2의 임시 프로필에서 이 매니페스트와 공증 빌드 10의 네이티브 호스트를 연결했다. 페어링·저장·재열기·잠금 시험이 통과했다. Mozilla가 서명한 설치본의 설치·업데이트 동의 화면은 별도 검증 항목이다.

## 비공개 창

창과 사이트별로 허용하면 채우기와 기존 패스키 로그인을 사용할 수 있다. 로그인 저장과 새 패스키 등록은 일반 창에서 한다. 비공개 창의 사이트 설정은 메모리에 유지되며 창을 닫으면 삭제된다. [Mozilla 비공개 탐색 정책](https://extensionworkshop.com/documentation/publish/add-on-policies/#additional-privacy-protocols) · [브라우저 세션 저장소](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/API/storage/session)

[백그라운드 자동 시험](../apps/extension/tests/policy.test.ts)은 비공개 창에서 금고 쓰기 요청이 호스트에 도달하기 전에 거부되는지, 승인한 창에서 채우기와 일반 창에서 저장이 가능한지 확인한다. [Chromium 팝업 시험](../apps/extension/tests/extension.spec.ts)은 시크릿 창 여부와 창 ID를 모의 입력해 실제 확장 UI의 조작 항목을 검사한다. 변경 후 Firefox 162.0.2 일반 창에서 공증 빌드 10 호스트와 페어링·저장·재열기·잠금이 통과했다.

설치된 Firefox 162.0.2의 일회용 프로필에서 Vaulta 개발용 확장을 설치했다. 추가 기능 관리자의 비공개 창 설정이 기본 거부임을 확인한 뒤 Vaulta만 허용했다. 브라우저 API가 비공개 탭과 창으로 보고한 서로 다른 두 창에서 각각 별도로 허용해야 채우기가 가능했다. 두 창 모두 로그인 저장과 새 패스키 등록 조작이 없었고, 기존 패스키 로그인 조작은 표시됐다. 첫 창을 닫으면 그 창의 세션 설정만 삭제됐다. 새 비공개 창은 다시 기본 거부였고 연결을 해제한 뒤 페어링과 이력도 없었다. 시험 사본의 합성 HTTPS 사이트에만 자동화용 권한을 부여했고, 채우기 요청을 받은 호스트는 합성 시험용이었다. [Firefox 비공개 창 권한](https://support.mozilla.org/en-US/kb/extensions-private-browsing)

정식 Chrome 159.0.8154.113의 일회용 헤드리스 프로필에서 시크릿 모드 설정이 기본으로 꺼져 있음을 확인하고 확장 관리 화면에서 Vaulta만 허용했다. 공증 빌드 12의 서명 호스트에 일반 창을 페어링해 합성 로그인을 저장했다. 실제 시크릿 창 A·B는 각각 허용한 뒤에만 채울 수 있었다. 시크릿 창에는 이력·저장·패스키 등록 조작이 표시되지 않았고 일반 창 이력과 금고 해시는 유지됐다.

A를 닫았을 때 해당 창의 권한·제한·선택만 세션에서 사라졌다. B는 세 값을 유지했고 새 C는 기본 거부 상태였다. B에서 채우기 승인을 대기시킨 뒤 연결을 끊자 값이 전달되지 않았고 창별 설정과 공유 이력이 비워졌다. 이전 토큰은 서명 호스트에서 페어링되지 않은 것으로 확인됐다. 개발용 시험 사본의 매니페스트에 합성 루프백 사이트 권한만 추가했고 확장 실행 파일은 제출용 ZIP과 일치했다. 승인은 시험 서비스가 처리했다.

## 재현 방법

macOS의 `/Applications/Firefox.app`과 저장소 내 `.tools/browser-matrix/` 아래의 `Google Chrome.app`, `Microsoft Edge.app`, `Brave Browser.app`, `Vivaldi.app` 중 시험할 것만 준비한다. 실행기는 번들 ID와 개발팀 ID를 `codesign`으로 검증하고 Gatekeeper 평가를 통과한 앱만 실행한다. 브라우저를 설치하거나 다운로드하지 않는다.

저장소 루트에서 실행한다. 브라우저 인수를 생략하면 선택한 모드로 다섯 브라우저를 모두 시도한다. 하나라도 실패하면 종료 코드가 0이 아니다.

```sh
(cd apps/extension && npm ci && npm run build)
scripts/build-bridge.sh
cargo build --locked -p native-host

node scripts/browser-matrix.mjs --service firefox chrome edge brave vivaldi
node scripts/browser-matrix.mjs firefox chrome edge brave vivaldi
node --test tests/browser-matrix/*.test.mjs

# Chrome 단독 재현
node scripts/browser-matrix.mjs --service chrome
node scripts/browser-matrix.mjs chrome
```
