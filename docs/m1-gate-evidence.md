# M1 출시 조건 점검

**공개 출시 보류.** 현재 macOS 후보는 소스 `372f063`에서 만든 공증 빌드 12다. 빌드 12에서 Firefox 기본 팝업과 Chrome 실제 툴바의 페어링·승인·거부·취소, 11→12 교체와 실패 후 11 원복을 확인했다. [빌드 12 검증](verification-results.md#공증-빌드-12와-firefox-기본-설정)

공증 빌드 11에서는 티켓이 붙은 ZIP, 10→11 교체·원복, 실제 APFS 공간 부족 후 저장·재열기, 두 금고 중 하나만 백업에서 복원, 실제 TXT·PDF 미리보기, 정식 Chrome 툴바의 실제 앱 승인과 거부, Firefox 팝업 탭의 승인 취소, 공증 CLI 잠금 중 첨부 저장창 닫힘을 이 Mac에서 확인했다. 최신 확장 제출 ZIP은 Firefox의 Basic 기본 HTTPS 포트 처리를 수정한 `51c8ad2`에서 빌드했다. [검증 대장](validation.md) · [확장 배치](verification-results.md#firefox-기본-포트-수정과-확장-제출본) · [출시 조건](release.md)

완료 전에는 첫 평가 환경의 완전 오프라인 Finder 실행, 스토어 서명본으로 브라우저 설치·업데이트·원복, 합성 데이터 사용자 베타와 독립 검토가 필요하다. 현재 확장은 Chrome·Firefox 제출용 ZIP과 Firefox 소스 ZIP까지 준비됐다. 소유자가 스토어 서명 설치본이 아직 없음을 확인했다. 배포물별 재배포 검토와 전용 비공개 신고 채널의 접근 권한 및 접수·회신 확인도 남아 있다.

## 다음 공증 후보에 반영할 변경

공증 빌드 12의 소스 `372f063`과 후속 지점 `54d9a55`를 비교했다. macOS 앱 변경은 Swift 파일 네 개에 있다. 여러 줄 로그인 메모 편집, 복구 키·단어·코드의 개별 공개·복사 접근성 이름, 작업 공간·항목·생성기·OTP 조작의 접근성 식별자가 포함된다. Rust 브리지, 네이티브 호스트, CLI와 패키징 입력은 같다. 해당 앱 변경과 CI에서 추가로 확인한 수정은 다음 공증 후보에 한 번에 반영한다. [검증 대장](validation.md) · [CI](https://github.com/jinzer0/vaulta/actions/runs/53051235543)

확장 런타임, 잠금 파일, 제출 스크립트와 네이티브 메시징 소스는 `51c8ad2`에서 `54d9a55`까지 같다. Chrome·Firefox 제출 ZIP의 해시와 고지, Firefox 소스 ZIP의 49개 파일을 대조했다. 이 변경 지점의 앱 배포에는 기존 제출 ZIP을 사용할 수 있다. [확장과 소스 ZIP 해시](verification-results.md#firefox-기본-포트-수정과-확장-제출본)

`8f8a81a`는 폴더 관리창 선택기의 접근성 식별자를 추가한다. 휴지통의 후속 변경은 시험 코드다. 배포 담당자 팀의 유효한 Developer ID Application 신원을 한 개 확인했고, 공증 프로필로 Apple의 빌드 12 제출 건과 `Accepted` 상태를 대조했다. Apple이 기록한 해시는 기존 제출 ZIP과 일치했다. 다음 후보의 일반 macOS 및 기본·상세·복구 자료 UI 작업은 같은 소스 커밋의 결과를 사용한다. [후속 CI](https://github.com/jinzer0/vaulta/actions/runs/53051779771)

## 빌드 7 시점의 83개 요구사항과 CI

| 단계 | GitHub 이슈 | 대장과 일치한 ID |
| --- | --- | ---: |
| 0 · 설계·배포 | [#2](https://github.com/jinzer0/vaulta/issues/2) | 2 |
| 1 · 금고 코어 | [#3](https://github.com/jinzer0/vaulta/issues/3) | 19 |
| 2 · macOS 앱 | [#4](https://github.com/jinzer0/vaulta/issues/4) | 27 |
| 3 · 브라우저 | [#5](https://github.com/jinzer0/vaulta/issues/5) | 20 |
| 4 · 개발자 도구 | [#6](https://github.com/jinzer0/vaulta/issues/6) | 15 |

대장과 이슈 체크리스트의 `(단계, ID)` 83쌍이 중복·누락 없이 일치했다. 점검 시 [로드맵 #1](https://github.com/jinzer0/vaulta/issues/1)과 #2–#6은 열려 있었고 83개 체크박스가 미선택이었다. [M1 마일스톤](https://github.com/jinzer0/vaulta/milestone/1)은 열린 이슈 5개, 닫힌 이슈 0개였고 GitHub 릴리스 목록은 비어 있었다. 대장에서 H10·H11·G15 세 행의 제한 열은 `—`이고 80개 행에는 제한 또는 남은 확인이 기록되어 있다. Phase 5는 M2에 속한다.

- 01:59 KST 조회에서 원격 `ci/m1-xcuitest-20261231`의 HEAD는 점검 대상과 같았다. `macos`는 검증 의존성 설치, `macos-ui`는 합성 데이터 XCUITest 단계에 있었다. 완료 후 같은 `headSha`의 두 작업 결론과 실패·건너뜀을 확인한다. [정확한 HEAD 실행](https://github.com/jinzer0/vaulta/actions/runs/53003744634)
- `e41490cab6d64391a4bac1042752370063329ec6`과 빌드 7 소스 `4a81f0e`의 일반·UI 작업은 모두 성공했다. 최신 HEAD의 잠금·재인증 뒤 지연된 브라우저 응답과 SSH 서명 거부는 기존 로컬 결과에 기록되어 있다. [이전 통합 CI](https://github.com/jinzer0/vaulta/actions/runs/52999609467) · [빌드 7 소스 CI](https://github.com/jinzer0/vaulta/actions/runs/52998273260) · [잠금 회귀 시험 결과](verification-results.md#병렬-재검증)
- 공유 M1 브랜치의 최신 관측값 `b5bb669ba71ae2f97d05dd73b167a8a42ba5aea5`는 점검 대상의 후속 커밋이다. 공증 앱 APFS 공간 부족 UI 시험 도구와 기록을 추가했고 패키지·고지·대장 입력에는 변경이 없었다. 이 커밋의 기록에는 시험 컴파일, 스텁으로 확인한 인자·장치 연결 및 정리, 비GUI 저장·재시도·원복 통과가 있다. 실제 공증 앱 APFS UI 결과와 이 후속 커밋의 원격 CI는 별도 증거가 필요하다.

## 보관된 패키지와 로컬 재현

| 파일 | 재계산한 SHA-256 |
| --- | --- |
| `Vaulta-0.1.0-build6-arm64.zip` | `660b97193aef4570cdb934fa9e58ac0f721739f3127f0903e5ae8893df5ef184` |
| `Vaulta-0.1.0-build7-arm64.zip` | `18c5606bab3f785a2e17be3c6c7cec79e1d626618012c2321196344470828b0d` |
| `Vaulta-M1-build6-7-device-kit.zip` | `6d68570083e954f8d00749bd084600599a0c61cd74aa5b57c670a8a0e9462174` |
| `Vaulta-M1-build6-7-offline-pinned-kit.zip` | `09d2d28514dd77df31652051bd65fa898724b2933e24257ac8147575cfb9315a` |
| `Vaulta-0.1.0-chrome-unsigned.zip` | `3d14b088095bd004831bac965152c5790eeb54e151767e00b51d49594162e7b3` |
| `Vaulta-0.1.0-firefox-unsigned.zip` | `077cbe60623e679955deee98d3e9bc53e12a162bb00cc270c4baef87764899cd` |

- **macOS** · 공증 ZIP 1–7의 해시를 소스의 고정값 7개와 대조했다. 빌드 7을 `ditto -x -k`로 격리 경로에 풀어 앱과 두 도구의 엄격한 Developer ID 서명, Hardened Runtime 및 타임스탬프를 확인했다. 세 arm64 CDHash가 보관된 Apple 로그와 일치했고 결과는 `Accepted`, 지적 사항 0건이었다. `stapler validate`와 이 Mac에서의 Gatekeeper 평가가 성공했다. 앱과 브라우저를 실행하지 않았다. [기기 시험 절차](device-checks.md) · [공증 결과](verification-results.md#macos-배포-후보-서명과-공증)
- **키트** · 두 키트를 각각 풀어 `scripts/test-device-offline.sh --pair 6-7 --check-kit`에서 `VAULTA_KIT_CHECK=PASS`를 확인했다. `offline-pinned-kit`의 스크립트 네 개는 점검 소스와 일치했다. 이전 키트는 네 개 중 `check-release.sh`만 일치했다. 이 명령의 통과 범위는 해시, 실행 권한과 도구 준비다. [업데이트와 원복](updates.md)
- **Chrome·Firefox ZIP** · 보관본 `dist/release/extensions/m1-notices/`의 두 ZIP을 표의 해시와 대조했다. 상위 폴더와 `unicode-17-notices/`에도 이름이 같은 이전 ZIP이 있고, 각각 최신본과 `Third-Party-Notices.txt`만 다르다. 최신 ZIP의 CRC와 항목 경로를 검사하고 잠금 파일이 같은 기존 Node 의존성 사본으로 임시 소스에서 다시 빌드했다. 각 ZIP의 파일 7개가 새 빌드와 바이트 단위로 일치했다. 두 매니페스트는 Vaulta `0.1.0`, MV3이고 고정 호스트 권한을 선언하지 않는다. Chrome의 매니페스트 키에서 계산한 `nogghgfkkepcmjpkgckkhjnofnnknmpg`와 Firefox의 `vaulta@vaulta.local`은 호스트 등록과 IPC에 지정된 ID와 일치했다. Firefox 매니페스트의 최소 버전은 140.0이다. [확장 매니페스트](../apps/extension/wxt.config.ts) · [로컬 호스트 등록](../scripts/install-native.sh)
- **라이선스** · 앱과 두 ZIP의 `LICENSE`가 저장소의 Apache-2.0 원문과 일치했다. macOS 앱의 고지는 Rust 1.101.0의 고정 의존성 목록을 사용한 `scripts/notices.py macos` 출력 및 세 제품의 292개 목록 항목과 일치했다. Rust 표준 라이브러리 HTML도 툴체인 원본과 일치했다. 앱 고지에서 EFF, 벤더링한 코덱, UniFFI, Public Suffix List와 Go `publicsuffix` 항목을 확인했다. 확장 고지는 두 브라우저에서 동일하며 Public Suffix List, Unicode 17.0.0, Go `regexp`, RE2 및 RE2/J의 원문을 포함했다. [고지의 고정 출처](../packaging/licenses/README.md)
- **실행 결과** · macOS 27.0 (26A425) arm64, Node 24.24.0과 npm 12.2.3에서 `npm run build`, `npm run typecheck`, 단위 시험 10개, Chrome 로더 모의 시험 5개, 고지·패키징 시험 12개가 통과했다. 고지 시험에 `VAULTA_CHECK_BUNDLES=1`을 적용해 두 확장 출력과 추출한 빌드 7을 함께 검사했다. `shasum -a 256`으로 보관 ZIP을 다시 읽어 해시를 계산했다. 확장 재현 비교 범위는 ZIP 안의 파일 바이트이며 앱은 기존 공증 ZIP을 사용했다.

## 브라우저 시험 근거와 출시를 막는 조건

기존 기록에는 Playwright 46건 통과 및 Firefox의 Chromium 전용 8건 건너뜀, 빌드 7의 서명 `native-host`를 쓴 Chromium 서비스 시험과 설치된 Firefox의 임시 확장 시험이 있다. 이들은 일회용 프로필, 개발용 확장, 시험용 승인 코드와 일부 시험용 도메인 권한을 사용했다. 이 점검에서 확인한 이전 `4a2b0c6` Playwright 결과 파일은 성공이었다. 별도의 단일 서비스 시험 로그는 브라우저 시작 단계에서 실패했다. 최신 소스의 서비스 시험 결과는 기존 검증 문서의 기록과 위의 정확한 CI 실행으로 추적한다. [기존 브라우저 시험 범위](browser-matrix.md) · [검증 결과](verification-results.md#확장-배포-고지-검증)

| 조건 | 남은 입력과 완료 증거 |
| --- | --- |
| A11 · 배포물 재배포 조건 | 최종 배포 파일과 SHA-256, 포함된 코드·생성물과 데이터의 목록을 확정한다. MPL 적용 소스에 대해 해당 버전에 맞는 소스와 수신자 안내를 확인하고, RE2JS 상위 포트의 정확한 개정 미확인 부분을 포함해 고지 검토 결과에 소유자 승인을 남긴다. [배포물별 검토](release.md#무료-기능과-고지) · [Mozilla MPL 안내](https://www.mozilla.org/en-US/MPL/2.0/FAQ/) |
| M10 · 스토어 서명과 설치, #5 · 브라우저 연결 | 소유자가 승인한 Chrome Web Store 항목 ID와 배포 채널, AMO 채널과 소스 제출용 재현 절차, 스토어 제공 설치본 및 업데이트·원복에 쓸 버전이 필요하다. Chrome 스토어 ID가 로컬 ID와 다르면 배포 전에 매니페스트 키, 호스트 등록 및 IPC 허용 목록을 맞춘 뒤 해당 앱·확장을 재검증한다. Mozilla 서명 XPI는 AMO 공개 배포와 자체 배포 여부도 기록한다. 깨끗한 일반 브라우저 프로필에서 정상 설치와 서명, 변조 거부, 업데이트·원복, 실제 앱 승인창을 거친 페어링·채우기·저장·잠금·연결 해제를 버전 및 해시와 함께 확인한다. [Chrome ID](https://developer.chrome.com/docs/extensions/reference/manifest/key) · [Chrome 원복](https://developer.chrome.com/docs/webstore/rollback) · [Firefox 서명](https://extensionworkshop.com/documentation/publish/signing-and-distribution-overview/) · [AMO 소스 제출](https://extensionworkshop.com/documentation/publish/source-code-submission/) |
| M10 · 실제 오프라인 macOS, A07·H06·D17 · 기기 흐름 | 빌드 11·12를 평가한 적 없는 Apple Silicon 환경에서 네트워크를 차단한 뒤 Finder 첫 실행과 교체·원복을 기록한다. 이 Mac에서 11→12 교체·원복은 표준 경로와 프로세스 IP 송신 차단에서 통과했다. 두 금고 재열기·복원은 빌드 11, 실기기 화면 잠금 중 Auto-Type 중단은 빌드 10에서 확인했다. 독립된 기기나 OS 계정에서 백업을 가져와 복원하는 시험은 남아 있다. [기기 검사](device-checks.md) · [검증 범위](updates.md) |
| M10 · 비공개 신고 | 소유자가 전용 채널과 담당자를 확정해야 한다. GitHub 조회에서 비공개 취약점 신고가 비활성화된 것을 확인했다. 전용 채널에서 합성 신고로 신고자·담당자만 접근할 수 있는지, 접수와 회신이 되는지 확인한다. [신고 정책](../SECURITY.md) |
| 합성 데이터 사용자 베타 | 소유자가 승인한 시험 참여자, 후보 버전과 합성 금고·사이트·작업 시나리오가 필요하다. 참여자가 직접 실행한 환경·결과, 실패와 재시험을 가려 기록한다. 이 점검의 모의 승인 및 자동 브라우저 시험과 별도의 출시 증거다. [베타 출시 조건](release.md#공개를-막는-조건) |
| 독립 보안 검토 및 재시험 | 구현과 독립된 검토자, 검토 범위, 정확한 커밋·배포물 및 비공개 결과 전달 경로가 필요하다. 발견 사항, 수정 커밋과 독립 재시험 결과를 기록한다. [보안 설계](security-design.md) · [로드맵의 M1 출시 조건](https://github.com/jinzer0/vaulta/issues/1) |

최종 승인에는 정확한 후보의 CI와 위 증거를 연결하고, [검증 대장](validation.md)의 남은 기기 검사를 소유자가 판정한 결과가 필요하다. 이 보고서는 식별 가능한 시험 데이터나 원본 로그를 포함하지 않는다.

## M1 수정 통합과 재검증

- 로컬 macOS 27.0 arm64에서 원본 M1 `2ac1df2`와 수정 통합본 `24affa2`의 `scripts/verify.sh`가 종료 코드 0으로 통과했다. KDBX 합성 자료·외부 도구 두 개, HFS+·APFS 임시 볼륨과 Git·SSH 루프백 시험을 활성화했다. 통합본에서는 일반·오프라인 금고, 연결 승인 취소, Rust·Swift·확장·배포 점검, Playwright와 실제 네이티브 호스트 연동을 확인했다. Swift는 52개 시험을 보고했으며 배포 점검 88개, 일반 Playwright 40개와 네이티브 호스트 연동 7개가 통과했다.
- 연결 요청의 승인 창을 해당 요청의 금고 세션과 취소 상태에 연결했다. 취소된 CLI 잠금 요청의 영향을 막고, 업데이트 원복 후 종료 신호의 종료 코드를 보존했다. 이 수정이 들어간 앱은 애드혹 개발 빌드로 조립·시험했다. 공개 후보에 사용할 수정본은 Developer ID 서명·공증 후 실기기 검증이 필요하다.
- `30578de`에서 추가된 공증 앱 APFS 시험 도우미 변경을 `57e55b3`에 통합했다. UI 명령의 구문 검사, APFS 도우미와 인자 처리 시험 12개, 복구 확인창 선택 회귀 시험을 다시 통과했다.
- 공증 빌드 7 직접 실행에서 쓰기 실패, 편집 초안과 두 금고 파일의 보존을 확인했다. macOS의 Automation 승인창이 다음 버튼을 가려 실제 과거 백업 복원과 두 금고 재열기는 미검증이다. CI가 자체 빌드한 UI 시험의 기존 통과 기록은 별도로 유지한다. [공증 앱 복구 전용 시험](../tests/macos-ui/README.md)
- 기존 공증 빌드 6·7과 수정한 업데이트 도구로 시험 키트 `Vaulta-M1-build6-7-offline-pinned-24affa2.zip`을 조립했다. SHA-256은 `5f02663e895113fe3af94a050b8826efb0afcd59a8f1b5908ca50576462ff253`이다. ZIP을 다시 풀어 키트 검사를 통과했다. 업데이트 프로세스와 자식의 네트워크 접근을 차단한 상태에서 6→7 교체와 시험용 티켓 변경 후 6 원복을 확인했다. 새 환경의 완전 오프라인 Finder 첫 실행과 업데이트는 별도 기기 시험으로 남긴다. [기기 시험지](device-checks.md)

## 공증 빌드 9 검증

- CI 브랜치 `ci/m1-xcuitest-20261231`에 단일 금고 페어링 수정과 회귀 시험을 통합했다. 이전 CI `2ac1df2`의 라이트·다크·저장 실패 및 백업 복구 XCUITest가 모두 통과했다. [이전 CI](https://github.com/jinzer0/vaulta/actions/runs/53003744634) · [빌드 9 소스 CI](https://github.com/jinzer0/vaulta/actions/runs/53006219261)
- 빌드 9의 Developer ID, Apple 공증, ZIP 재추출과 Gatekeeper를 확인했다. 이 Mac에서 프로세스의 IP 송신을 제한한 고정 ZIP 시험은 1→2와 8→9 교체 및 실패 후 원복을 통과했다. 기기 전체가 오프라인인 깨끗한 환경의 Finder 첫 실행, 서명된 앱의 GUI 복구·APFS 부족, 실제 화면 잠금 중 Auto-Type은 남아 있다. [배포 검증](verification-results.md#병렬-재검증)

## 공증 앱의 복구와 APFS 시험

- macOS 27.0에서 공증 빌드 9의 복구 XCUITest가 실제 백업 복원과 두 금고 재열기까지 통과했다. 같은 소스 `e1d9db7`의 GitHub Actions UI 작업도 통과했다. [복구 기록](verification-results.md) · [원격 UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53006219261/job/164124467592)
- 공증 빌드 10은 실제 APFS 공간 부족, 기존 파일과 초안 보존, 공간 확보 후 저장과 재열기를 통과했다. 9→10 고정 ZIP 교체와 실패 뒤 9 원복은 시험 프로세스의 IP 송신을 제한해 확인했다. 깨끗한 환경 전체의 오프라인 Finder 첫 실행과 실제 화면 잠금 동안 Auto-Type은 남아 있다. [배포 검증](verification-results.md) · [빌드 10 소스 CI](https://github.com/jinzer0/vaulta/actions/runs/53007040057)

## 공증 빌드 10의 최종 CI와 배포 ZIP 점검

- 빌드 10 소스 `79485d8`의 일반 macOS·UI 작업이 모두 성공했다. 그 뒤 배포 ZIP의 고지 검사와 9→10 실기기 키트를 추가했다. 고지 검사는 공증 앱과 두 확장 제출 ZIP에서 통과했다. [빌드 10 CI](https://github.com/jinzer0/vaulta/actions/runs/53007040057) · [고지 대조](release.md#무료-기능과-고지)
- 실제 화면 잠금 중 Auto-Type 입력이 7자에서 중단되고 해제 후 금고 잠금이 확인됐다. 화면 전환 구간의 입력 간섭과 관찰 시간 제한은 검증 대장에 남겼다. 처음 평가하는 환경의 완전 오프라인 Finder 첫 실행과 교체·원복도 남아 있다. [검증 대장](validation.md)

## 스토어 제출 파일 재현

- `459695a`의 Chrome·Firefox ZIP과 Firefox 소스 ZIP을 검증했다. 소스 ZIP 자체에서 다시 빌드한 두 확장의 파일을 배포 ZIP에 대조했다. Firefox의 네이티브 메시징 데이터와 설치 고지를 맞췄고 빌드 10의 공증 호스트와 연결했다. 스토어 등록 ID, 배포 채널, 서명본과 설치·업데이트·원복은 남아 있다. [확장 배포 기록](verification-results.md#확장-배포-고지-검증) · [Mozilla 데이터 고지](https://extensionworkshop.com/documentation/publish/add-on-policies/#data-collection-and-transmission-disclosure-and-control)
- `b495988`에서 비공개 창의 로그인 저장과 새 패스키 등록을 막았다. 확장 시험과 Firefox 일반 창의 공증 호스트 연결, 새 제출 ZIP 3개의 재현과 해시 검사를 통과했다. [검증 결과](verification-results.md#확장-배포-고지-검증)
- `5bf2c35`에서 패스키의 호스트 전송 직전 활성 탭 검사를 추가했다. 단위 18건, Playwright 40건, Chromium 통합 7건, 실제 Firefox 일반 창의 빌드 10 호스트 연결과 동일 소스 ZIP 재현을 확인했다. [확장 후보 CI](https://github.com/jinzer0/vaulta/actions/runs/53010642962)

## Auto-Type 화면 잠금 재시험

- 공증 빌드 10에서 실제 macOS 화면 잠금 전에 합성 입력 19자가 B에 전달됐다. 잠금 뒤 추가 입력이 없고 해제 뒤 공증 CLI에서 잠긴 금고를 확인했다. 같은 파일을 재열고 B의 연속 초점을 33.745초 관찰했다. 잠금 없는 1,200자 대조 실행은 26.738초였다. [검증 결과](verification-results.md) · [수신기와 판정 절차](../tests/macos-ui/README.md#auto-type-during-a-macos-screen-lock)

## Firefox 비공개 창과 배포 고지

- 설치된 Firefox 162.0.2의 정상 권한 화면에서 개발용 Vaulta의 비공개 창 사용을 허용했다. 실제 창 두 개의 개별 허용·채우기·설정 삭제를 확인했다. 스토어 서명 설치본의 검증은 계속 남아 있다. [브라우저 검증](browser-matrix.md#비공개-창)
- 빌드 10의 plist에서 패키징 빌드 번호를 대조하고, 현재 앱·확장 ZIP 네 개를 소스와 해시로 기록했다. RE2JS 2.13.1의 패키지와 Git 태그, macOS MPL 데이터의 정확한 원문과 생성 테이블을 확인했다. [배포 고지 기록](verification-results.md#확장-배포-고지-검증)

## 실제 앱 브라우저 승인과 배포 키트

- 공증 빌드 10의 실제 앱 승인창과 Firefox 162.0.2를 연결했다. 페어링과 필드 확인, 채우기·저장 거부 후 재승인, 잠금과 기존 연결 차단, 같은 금고 재열기 뒤 저장값 대조를 통과했다. 앱과 번들 호스트의 IP 송신을 차단한 실행도 통과했다. [실제 승인창 시험](browser-matrix.md#공증-앱의-실제-승인창)
- 빌드 1·2 고정 ZIP 키트에 `38638fa`의 스크립트를 담고 재추출했다. 프로세스 격리 상태에서 빌드 2 교체와 실패 시 빌드 1 원복을 통과했다. 첫 설치 전에 기기 전체 연결을 끈 시험은 남아 있다. [업데이트 시험](updates.md#신뢰하는-zip-두-개로-오프라인-업데이트)

## Chrome 계정 선택과 저장 회귀 시험

- Chrome 159.0.8154.113의 실제 툴바 팝업과 공증 빌드 10의 승인창에서 페어링, 채우기 거부 후 동명 계정 선택 및 승인을 확인했다. Chrome 웹 스토어와 Firefox 서명 설치본이 준비되면 설치·업데이트·복원 검증을 진행한다. [브라우저 시험](browser-matrix.md#공증-앱의-실제-승인창)
- 저장 실패 뒤 백업 동기화 재시도, 관리 스냅샷의 읽기 전용 처리와 잠금 시 첨부 저장창 취소를 보강했다. 최적화 개발 후보를 조립해 앱과 보조 도구의 애드혹 서명을 확인했다. [자동 회귀 시험](verification-results.md#저장-재시도와-첨부-저장창-회귀-시험)
- 이 Mac의 최적화 개발 후보에서 실제 AppKit 저장창의 파일명을 확인한 뒤 합성 금고를 잠갔다. 저장창이 닫혔고 내보내기 파일이 생기지 않았다. 이번 통합 소스의 macOS 및 UI 작업을 시작했다. [GitHub Actions](https://github.com/jinzer0/vaulta/actions/runs/53014570981)
