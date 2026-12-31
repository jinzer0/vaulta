# M1 로컬 검증 결과

2026-12-31 · macOS 27.0 (26A425) arm64 · Vaulta 0.1.0 (1) · 개발용 임시 서명

**공개 출시 보류.** 합성 데이터만 사용했다. [요구사항 83개](validation.md)는 Phase 0부터 순서대로 2개, 19개, 27개, 20개, 15개다. 아래 시험 수에는 같은 요구사항을 서로 다른 계층에서 검증한 경우가 포함된다.

## 소유자 결정

[Phase 0–5](milestone-1.md)를 승인했다. Phase 5는 M2에 속하며 아래 M1 집계에서 제외한다. 자체 개발분에는 Apache-2.0을 선택했고 GitHub 비공개 취약점 신고 기능은 활성화하지 않기로 했다. 이 결정은 시험 결과 및 출시 승인과 별도로 기록한다.

GitHub 설정 조회에서 비공개 취약점 신고는 비활성 상태였다. 검증한 배포 후보에는 Apache-2.0 원문이 포함됐다. GitHub 기본 브랜치의 라이선스 메타데이터는 비어 있었다.

## 자동 검증

[재현 환경](release.md)에서 합성 자료와 외부 KDBX 도구 두 개, Git 루프백, 두 가지 임시 디스크 시험을 활성화하고 작업 트리에서 [검증 스크립트](../scripts/verify.sh)를 실행했다. **자동 테스트 305개와 별도 시나리오 2개가 통과**했고 종료 코드는 0이었다. 실행 도중 보완한 CLI 시험은 두 건을 다시 실행해 확인했다. 별도 소스 사본에서는 최적화 빌드와 후보 검사를 실행했다. 아래 집계는 전체 스크립트 1회에 해당하며, 브라우저 설치본 5종과 후보 빌드 검사는 합산하지 않았다.

| 시험 | 통과 | 범위 |
|---|---:|---|
| Rust | 153 | 기본 100개, 수정 코덱 34개, 상위 프로젝트 합성 자료 4개, 디스크 1개, Git·SSH 3개, 비교기 10개, 외부 연동 1개. 자식 프로세스 5건과 두 번째 파일시스템의 반복 1건 제외 |
| Swift Testing | 51 | 앱 모델, 실제 UniFFI 서비스, 첨부·잠금, 설정, 시스템 알림, OTP, SSH와 화면 밖 창의 접근성 검사 |
| TypeScript | 10 | 확장 정책과 패스키 |
| Node.js | 5 | Chrome의 개발용 확장 로드와 팝업 실행 |
| Python | 40 | 브라우저 등록·복구, 로그, 번들, 고지, 서명 거부와 업데이트 원복 |
| Playwright | 46 | Chromium 24개, Firefox 16개, Chromium과 제품 서비스 연동 6개. Firefox에서 Chromium 전용 8개 생략 |

- **오프라인** · 별도 [Swift 시나리오](../tests/offline/Offline.swift)에서 송수신이 차단된 프로세스 세 개에 암호화 파일을 전달했다. 생성·재열기·검색·OTP·편집·영구 삭제를 확인했다. 내보낸 암호화 파일만 남기고 원본·기존 홈·백업을 삭제했다. 새 홈에서 내보내기 파일을 열어 자격증명·OTP·편집 내용·삭제 상태·첨부 바이트를 대조했다.
- **저장 실패** · [HFS+ 64 MiB와 APFS 128 MiB 임시 볼륨](../scripts/test-disk-full.sh)에서 백업과 임시본 작성, 복원 중 공간 부족을 재현했다. 원본이 유지됐고 공간 확보 후 저장과 복원에 성공했다.
- **첨부 미리보기** · [별도 시험](../scripts/test-preview.sh)에서 파일 쓰기와 통신을 차단하고 앱의 TXT 디코딩과 PDF 두 페이지의 픽셀을 확인했다. 운영체제의 검색 색인과 충돌 보고서는 조사하지 않았다.
- **화면 접근성** · [AppKit과 SwiftUI](../apps/macos/Tests/VaultaTests/WorkspaceUITests.swift)에서 밝은 모드와 어두운 모드별로 접근성 레이블, 빠른 검색 결과 선택, 비밀값 표시·숨김, 잠금 후 상세 제거와 저장 오류 시 초안 보존을 확인했다. 화면 밖 창에서 모의 서비스와 접근성 동작으로 실행했다. 실제 VoiceOver 음성 출력과 물리 키보드 포커스는 미검증이다.
- **잠금과 권한** · [OpenSSH와 Git](../crates/vault-cli/tests/ssh.rs)으로 다시 연 금고의 키를 사용해 커밋 서명과 루프백 원격 인증을 확인했다. 잠금 중 요청과 만료 인증서는 거부됐다. [Chromium 승인 시험](../apps/extension/tests/service.spec.ts)에서 승인 대기 중 탭이나 출처가 바뀌면 값이 전달되지 않았다. [시스템 알림 시험](../apps/macos/Tests/VaultaTests/SystemEventsTests.swift)은 잠자기·세션 비활성화·화면 잠금 알림을 주입해 이전 승인과 클립보드 정리를 확인했다. OTP·SSH·생성한 자격증명의 응답이 편집 대상 변경 후 적용되지 않도록 수정했다.
- **터미널** · [가상 터미널 시험](../crates/vault-cli/tests/workflow.rs)으로 비밀번호 입력 중 외부 SIGINT가 터미널 설정을 남기는 오류를 재현했다. 수정 후 최적화 빌드에서 6회 연속 통과했다. SIGTERM·SIGHUP·Ctrl+C·D, 잠금 중 출력 취소와 재인증 후 이전 요청 거부도 확인했다.
- **호환성** · [후보 3개와 외부 도구 2개](compatibility.md)의 비교 60행이 기록과 일치했다. 외부 도구가 저장한 24개 파일을 두 방식으로 재저장한 48회에서 추가 차이는 없었다. [제품 경로](../crates/vault-core/tests/external.rs)에서 KeePassXC CLI와 MacPass의 KeePassKit으로 각각 수정한 파일을 별도 편집본으로 저장한 뒤, 외부 도구로 다시 편집해 Vaulta에서 읽었다. 최초 외부 저장에서 사라진 데이터는 복구되지 않는다. 별도 사본을 병렬 검증할 때 KeePassXC의 4.1 키 파일 편집이 한 차례 거부됐다. 같은 조건으로 단독 실행하자 60행과 재저장 48회가 모두 일치했다. 도구마다 홈 디렉터리를 분리한 뒤 KeePassXC 시험 세 개를 각각 12행씩 병렬로 실행했을 때 거부는 재현되지 않았다. 최초 원인은 확인하지 못했다. 최종 비교에서는 외부 도구의 네트워크 접근을 차단하고 금고 루트 UUID와 이력에 보관된 사용자 필드·XML·첨부도 대조했다.
- **쓰기와 백업** · 자식 프로세스가 파일 핸들을 물려받았을 때 다음 저장이 간헐적으로 거부되던 문제를 수정했다. 저장 계층 시험을 병렬로 50회 반복한 결과 수정 전 46회에서 수정 후 50회로 통과 횟수가 늘었다. 공증 빌드 5 이후 소스에서 금고 생성과 내보내기에도 편집용 사본의 백업 경로 검사를 적용했다. 삭제된 금고의 백업을 이어받거나 다른 금고의 관리 대상 백업 이름으로 게시하는 동작을 두 회귀 시험으로 재현했다. 수정 후 회귀 시험 두 건을 포함한 저장·코어 시험 42건이 통과했다.
- **패스키** · [협력 페이지와 서버 라이브러리](../apps/extension/tests/passkeys-service.ts)가 ES256과 EdDSA 등록·로그인 응답을 검증했다. 삭제한 자격증명 사용과 다른 RP 요청은 거부됐다. 암호화한 내보내기 파일을 새 프로세스에서 다시 열어 원래 RP에서 인증하고 PRF 결과를 대조했다.
- **브라우저** · [서명된 설치본 시험](browser-matrix.md)에서 Firefox·Chrome·Edge·Brave·Vivaldi 모두 제품 호스트와 Swift 서비스로 로그인·OTP·가입·변경·재열기를 통과했다. 합성 호스트 시험도 5종 모두 통과했다. Chrome·Edge·Brave는 실제 확장 팝업과 `activeTab`을, Firefox·Vivaldi는 시험 사이트 권한을 추가한 복사본과 탭을 사용했다. Brave는 Chrome과 공유하는 등록 경로를 명시적으로 선택했다. 앱 승인은 시험 프로세스가 처리했다.
- **배포 검사** · 최적화한 arm64 앱과 두 보조 실행 파일의 임시 서명을 검증했다. Developer ID가 없는 후보는 배포 검사에서 거부됐다. 앱의 라이선스 고지를 다시 생성해 바이트 일치를 확인했다. 최적화한 CLI와 호스트로 격리된 Swift 서비스에서 페어링·검색·선택 필드 전달·잠금 시 거부를 검증했다. GUI를 직접 열지는 않았다. 변조한 후보 사본 4개가 모두 거부됐다. Command Line Tools의 라이브러리와 프레임워크 검색 경로 두 곳이 없다는 링커 경고가 있었다. npm과 Cargo 감사에서 알려진 취약점은 보고되지 않았다. Rust 빌드 의존성 `basic-toml`과 비교 실험의 `chrono`에는 유지보수 중단 경고가 있다.

## 라이선스 반영 후 재검증

개발용·최적화 macOS 앱과 Chrome·Firefox 확장을 다시 빌드했다. 네 번들에 포함된 [Apache 2.0 원문](../LICENSE)이 저장소 원본과 바이트 단위로 일치했다. 두 앱의 임시 서명을 확인했다. Python 시험 41개와 확장 단위 시험 10개가 통과했다. 확장 소스맵에서 WXT와 `@wxt-dev/browser`의 코드가 포함된 것을 확인하고 두 패키지의 라이선스 고지를 추가했다. 호환성 표 대조에는 위 통합 실행 로그를 사용했다.

## 실제 macOS UI 시험

macOS 27.0에서 Xcode 27.3과 XcodeGen 2.49.1로 [XCUITest](../tests/macos-ui/README.md)의 라이트·다크 케이스 2개를 실행해 모두 통과했다. 두 테마에서 실제 앱의 화면 모드, 합성 금고 생성, 로그인 저장과 마스킹, 단축키 잠금, 재실행·재열기, 검색과 표시를 확인했다.

러너 프로필은 샌드박스가 허용하는 임시 경로에 만들었다. SwiftUI 명령 메뉴를 분리하고 메뉴 막대 설정의 반복 갱신을 차단해 시작 충돌을 수정했다. 설정 회귀 시험은 이전 코드에서 실패했고, 수정 후 해당 시험을 포함한 Swift 테스트 52개가 통과했다. 위 통합 집계와는 별도 실행이다.

## macOS 배포 후보 서명과 공증

Vaulta 0.1.0 (빌드 1, arm64)의 최적화 후보 복사본을 Developer ID Application으로 서명했다. 앱과 `native-host`, `vaulta` 모두 동일한 팀의 서명, Hardened Runtime, 보안 타임스탬프를 확인했다. Apple 공증 상태는 `Accepted`이며 공증 로그에 경고와 오류가 없었다.

공증 티켓을 앱에 붙이고 `Vaulta-0.1.0-build1-arm64.zip`으로 다시 묶었다. 새 폴더에 압축을 풀어 파일 내용과 권한, 공증 로그의 실행 파일 CDHash, 티켓과 코드 서명을 대조했다. 검역 속성을 부여한 재추출 앱을 Gatekeeper가 `Notarized Developer ID`로 승인했고 `syspolicy_check distribution`도 통과했다. 앱 본체와 네이티브 호스트의 변조 사본, 잘못된 팀 ID는 거부됐다. 두 보조 도구의 시작과 [같은 빌드 재설치 거부](updates.md)를 이 Mac에서 확인했다.

## 공증된 빌드 업데이트와 원복

같은 소스에서 빌드 번호를 2로 올려 Developer ID 서명, Apple 공증, 티켓 첨부와 ZIP 재추출을 마쳤다. 공증 로그의 경고와 오류는 0건이었다. 재추출한 빌드 2를 Gatekeeper와 `syspolicy_check`가 승인했다.

[공증 빌드 검증](updates.md)에서 실제 업데이트 명령으로 빌드 1을 빌드 2로 교체했다. 별도 시나리오에서는 교체 후 서명 오류를 유도해 빌드 1의 원래 inode, 전체 파일 내용과 권한, 서명과 티켓이 돌아오는지 확인했다. 교체된 빌드 2와 복구된 빌드 1 모두 실제 앱이 시작했고, CLI가 잠긴 상태를 확인했다. 최종 배포본 두 앱의 식별자, 빌드 번호와 실행 파일 CDHash를 Apple 공증 기록에 대조한 뒤 같은 교체·원복 시험을 다시 통과했다. 기존 업데이트 단위 시험 9개도 통과했다. 이 Mac의 임시 폴더에서 실행했고 별도 Mac의 오프라인 시험은 남아 있다.

빌드 3은 Auto-Type 앱 전환과 CLI 터미널 취소를 수정한 커밋 `6fcb824`에서 빌드했다. 앱과 두 도구를 Developer ID로 서명했고 Apple 공증 기록은 `Accepted`, 경고·오류 0건이었다. 티켓을 첨부한 ZIP을 재추출해 Gatekeeper와 `syspolicy_check distribution`, 변조 거부를 확인했다. 격리된 런타임에서 재추출 앱을 시작했고 CLI는 잠긴 상태를 보고했다. 빌드 2→3의 교체와 실패 후 빌드 2 복원도 이 Mac의 임시 설치 위치에서 통과했다. 두 원본과 인접 합성 파일을 보존했다. [업데이트 검증](updates.md) · [소스 커밋](https://github.com/jinzer0/vaulta/commit/6fcb824359dfa2df3292508df7e7bd75801133da)

빌드 4는 Public Suffix List와 Go·Rust 표준 라이브러리 고지를 포함한 커밋 `51f676d`에서 빌드했다. 앱과 두 도구의 Developer ID 및 Hardened Runtime을 확인했다. Apple 공증은 `Accepted`였고 경고·오류는 0건이었다. 티켓을 첨부한 ZIP을 재추출해 Gatekeeper, `syspolicy_check distribution`과 변조 거부를 확인했다. 빌드 3→4 교체와 교체 후 검증 실패 시 빌드 3 복원도 이 Mac에서 통과했다. [업데이트 검증](updates.md) · [소스 커밋](https://github.com/jinzer0/vaulta/commit/51f676d1fa65841fa3c23892295395589c170251)

빌드 4 ZIP을 새 경로에 재추출하고 검역 속성을 부여한 뒤 서명된 실행 파일을 시작했다. 동봉된 CLI가 잠긴 금고 상태를 보고했다. LaunchServices로 열면 빌드 3과 4 모두 시스템의 첫 실행 승인을 기다렸다. 기본 실행과 사용자 Applications의 임시 설치 위치에서도 승인 전에는 IPC가 열리지 않았다. macOS 로그에서 승인 대기와 확인창 요청을 확인했다. 시험용 설치를 제거했고 기존 환경 설정은 바뀌지 않았다.

빌드 5는 macOS IPC 오류를 수정한 `27fd88f`에서 빌드했다. 앱과 두 도구의 Developer ID, Hardened Runtime과 타임스탬프를 확인했다. Apple 공증은 `Accepted`였고 지적 사항은 0건이었다. 세 실행 파일의 CDHash를 공증 로그와 대조했다. 티켓을 첨부한 ZIP을 재추출해 엄격한 서명, Gatekeeper, `syspolicy_check distribution`과 변조 거부를 확인했다. 같은 추출본의 CLI로 세 병렬 실행에서 재승인한 2 MiB 첨부 전송 15건을 바이트 단위로 대조했다. 잠금·재인증 후에는 기존 전송이 16 KiB에서 중단됐다. [업데이트 검증](updates.md) · [소스 커밋](https://github.com/jinzer0/vaulta/commit/27fd88fe4e5548873e69f70046756f2e1c3e53ff)

빌드 6은 다른 금고의 백업으로 생성·내보내기 하는 동작을 차단한 `52f7f7d`에서 빌드했다. 이 Mac의 실제 APFS 시험에서 용량 부족 시 원본 보존, 재시도와 복원을 확인했다. Apple 공증 결과는 `Accepted`였고 지적 사항은 0건이었다. 세 실행 파일의 CDHash가 공증 로그와 일치했다. 티켓을 첨부한 ZIP 재추출본이 Gatekeeper, `syspolicy_check distribution`, 변조 거부를 통과했다. ZIP의 SHA-256은 `660b97193aef4570cdb934fa9e58ac0f721739f3127f0903e5ae8893df5ef184`다. [업데이트 검증](updates.md) · [소스 커밋](https://github.com/jinzer0/vaulta/commit/52f7f7dba2587df1d7868dae66b027aeb375e83a)

재추출한 빌드 6 CLI와 같은 소스의 `VaultService`에서 직접 경로와 심볼릭 링크를 통한 관리 백업 이름, 백업이 남은 이전 금고 이름으로 생성·내보내기를 요청했다. 모두 거부됐고 백업 바이트와 일반 암호화 내보내기가 확인됐다. 후속 독립 검수에서 찾은 대소문자 변형, 긴 파일명, 게시 직전 백업 경로 변경은 별도 저장 계층 회귀 시험으로 다룬다.

빌드 5·6 기기 시험 키트는 재추출 후 두 ZIP과 스크립트 네 개의 해시 검사를 통과했다. 변조한 빌드 6 ZIP과 다시 작성한 목록 해시를 받았을 때 고정된 빌드 해시 검사에서 거부했다. 새 macOS의 오프라인 실행 결과는 기기 시험지에 별도로 남긴다. [시험 절차](device-checks.md)

빌드 7은 대소문자 변형, 긴 내보내기 이름과 게시 직전 백업 경로 검사를 보강한 `4a81f0e`에서 빌드했다. Apple 공증 결과 `Accepted`, 지적 사항 0건이었고 세 실행 파일의 CDHash가 공증 로그와 일치했다. 티켓 첨부와 ZIP 재추출 후 Gatekeeper, 배포 평가와 변조 거부를 확인했다. 이 Mac에서 공증된 6→7 교체 및 실패 유도 후 빌드 6 원복을 확인했다. ZIP의 SHA-256은 `18c5606bab3f785a2e17be3c6c7cec79e1d626618012c2321196344470828b0d`다. [업데이트 검증](updates.md) · [소스 커밋](https://github.com/jinzer0/vaulta/commit/4a81f0e36893cfad0a6be79adec544be3e520543)

빌드 6·7 시험 키트를 재추출해 고정 ZIP 해시와 스크립트를 대조했다. 빌드 7 ZIP을 변조하고 키트의 SHA-256 목록도 갱신한 경우는 고정 해시 검사에서 거부됐다. 시험 키트 SHA-256은 `6d68570083e954f8d00749bd084600599a0c61cd74aa5b57c670a8a0e9462174`다. [기기 시험 절차](device-checks.md)

공증 빌드 7의 재추출본 CLI와 같은 소스의 `VaultService`를 세 일회용 실행에서 병렬 시험했다. 세 실행 모두 병합 충돌에서 원본 암호화본 보존, 다른 금고의 백업 복원 거부, 원래 항목 ID와 첨부 복구, 선택 필드만 전달을 확인했다. 잠금·재인증 전의 첨부 전송은 이미 버퍼링된 16 KiB만 전달하고 종료 코드 3으로 중단됐다. 새로 승인한 2 MiB 첨부는 세 실행에서 모두 전체 바이트가 일치했다.

빌드 7과 동일한 KDBX 제품 소스에서 KeePassXC 2.8.0과 MacPass 0.8.2의 KeePassKit 3.3.1을 사용했다. 비교표 60행과 외부 저장 24건의 재저장 비교 48개가 기준과 일치했다. Rust의 외부 편집 왕복 시험과 release FFI를 연결한 Swift의 `externalCopyThroughBridge`도 통과했다. 재추출한 공증 빌드 7 CLI를 시험용 `VaultService`와 연결한 별도 실행에서는 KeePassXC로 첨부가 든 내보내기 사본을 편집했다. CLI로 읽기 전용 재열기 후 기존 항목 UUID, 수정된 사용자명과 4 KiB 첨부를 확인했다. 쓰기 요청은 종료 코드 4로 거부됐고 원본과 편집 사본의 암호화 바이트가 유지됐다. [KDBX 비교표](compatibility.md)

이 Mac의 Xcode 27.3에서 복구 XCUITest가 재추출한 공증 빌드 7을 번들 URL로 직접 실행했다. 두벌식 한글 입력 소스에서는 첫 금고 생성 단축키 뒤 입력 화면이 열리지 않았다. ABC로 바꾼 같은 시험에서는 두 금고 생성과 항목 저장, 읽기 전용 저장 실패, 초안 보존과 두 암호화 파일의 바이트 불변을 확인했다. 다음 단계는 `Discard unsaved changes?` 확인창을 찾지 못해 중단됐다. 시험 종료 후 원래 입력 소스를 복원했다. [직접 실행 절차](../tests/macos-ui/README.md)

공증 빌드 7의 축소 재현에서 Xcode의 히트 테스트가 Vaulta 복구 버튼 위치에서 macOS `UserNotificationCenter` 창을 찾았다. 확인창 탐색에는 편집 시트 하나만 있었고 확인 버튼 두 개는 모두 0개였다. 시험 종료 후에도 화면 위 시스템 알림 창 하나가 남아 있었다. 복구 시험에 버튼을 실제로 클릭할 수 있을 때만 진행하도록 검사와 고정 진단을 보강했다.

이후 같은 공증 빌드 7의 내용·권한·ACL과 서명을 대조한 사본으로 복구 시험만 다시 실행했다. ABC에서 금고 생성과 저장 동작까지 진행했다. `Review recovery` 버튼이 클릭 가능한 상태가 되지 않아 `recovery-review-not-hittable`과 종료 코드 65를 기록했다. 히트 테스트에서 `UserNotificationCenter`가 관측됐으며 시험 종료 후 두벌식 한글 입력 소스를 복원했다.

공증 빌드 9의 검증된 배포 ZIP을 이 Mac에 새로 풀어 `--exact-app … --recovery-only`를 실행했다. macOS 27.0 (26A425)에서 `testFailedSaveAndBackupRecovery()`가 종료 코드 0으로 통과했다. 쓰기 거부 후 초안과 두 금고 파일을 확인하고, 앞선 백업을 선택해 복원한 파일과 원본 백업의 바이트를 대조했다. 두 번째 금고는 그대로였으며 앱을 종료해 다시 연 뒤 두 금고에서 예상 항목을 찾았다. 이 실행 중 `Developer Tools` 창은 관측되지 않았다. [복구 시험](../tests/macos-ui/README.md)

## 이 Mac에서 추가 시험

- **네트워크 차단 업데이트** · 공증 ZIP에서 추출한 빌드 1·2와 실제 업데이트 도구를 사용했다. 도구와 자식 프로세스의 네트워크를 차단하자 기존 빌드 1의 `stapler validate`가 CloudKit 접속 단계에서 오류 68로 종료됐다. 교체 전에 중단되어 이 조건의 업데이트와 교체 후 원복은 미검증이다. 첫 실행 여부와 별도로 판단해야 한다. Mac 전체의 연결을 끊는 시험은 수행하지 않았다.
- **배포 시험 키트** · 두 배포 ZIP과 시험 스크립트를 묶고 새 위치에 풀어서 파일 해시, 실행 권한과 환경 점검을 통과했다. 연결된 네트워크에서 시험을 시작하면 기본 경로 검사에서 중단된다. [실기기 시험지](device-checks.md)에 Gatekeeper 판정과 업데이트 결과를 기록하는 방법이 있다.
- **빌드 3→4 시험 키트** · `61004ae`의 `--pair 3-4`로 공증 ZIP과 시험 스크립트를 묶었다. 완성한 키트를 다시 풀어 해시와 실행 권한을 확인했다. 두 앱의 추출 시험에서는 검역 속성이 붙었고 코드 서명이 유효했다. 연결이 활성인 상태의 `--stage`는 기본 경로 검사에서 중단됐다. 기존 1→2 키트도 계속 사용할 수 있다. [실기기 시험지](device-checks.md)
- **공증 빌드의 실제 창** · 빌드 2에서 격리된 홈과 합성 금고로 Work 항목을 열었다. VoiceOver가 켜진 상태에서 ⌘K 빠른 검색, 결과 선택 후 상세로 포커스 이동, Tab과 Space로 편집 열기, Escape로 취소를 확인했다. 접근성 트리의 상세 비밀번호는 `Hidden`으로 표시됐고 편집 필드는 보안 입력이었다. 기기 사용자도 가린 값이 `Hidden`으로 표시됐다고 확인했다. 이 세션에서는 시스템 음성을 녹음할 수 없었다.

## 회귀 시험과 CI 준비

- [금고 엔진 시험](../crates/vault-core/tests/engine.rs) 20개가 통과했다. KeepassXCR 0.3.1에서 쓴 실제 Twofish KDBX 4.1 금고를 같은 도구로 재열었다. Vaulta는 미지원으로 거부했고 파일 내용과 inode, 수정 시각을 보존했다. 세션과 백업을 만들지 않았다.
- [CI 워크플로](../.github/workflows/verify.yml)에 Python 3.13, Xcode 26.3과 도구 사전 점검을 지정했다. 로컬에서 YAML 및 셸 구문을 검사했다. 합성 KDBX 자료 15개를 공개 주소에서 받아 체크섬을 확인한 뒤 코덱 시험 4개가 통과했다. GitHub Actions에서 전체 검증과 UI 작업을 독립적으로 시작했다. [CI 실행](https://github.com/jinzer0/vaulta/actions/runs/52970614714)
- Swift 모델의 두 금고 복구 시험과 검색 결과 회귀 시험 두 건이 통과했다. XCUITest 결과가 비어 있을 때 원래 종료 코드를 보존하도록 고쳤고 [로그 검사](../tests/test_logging.py) 3개가 통과했다.
- **공증 빌드 2에서 금고 복원** · 합성 금고 복사본의 쓰기 권한을 제거하고 실제 편집 화면에서 저장했다. 읽기 전용 오류가 표시됐고 초안과 저장 전 파일 내용이 유지됐다. 권한을 복구한 뒤 초안을 폐기하고 백업 목록에서 이전 버전을 선택했다. 복원본과 선택한 암호화 백업이 바이트 단위로 같았고, 별도 합성 원본은 그대로였다. 복원본을 잠그고 다시 열어 이전 항목 2개를 확인했다. 이 과정은 쓰기 권한 실패를 다뤘다.
- 추가한 [복구 XCUITest](../tests/macos-ui/VaultaRecoveryUITests.swift)는 컴파일됐다. 이 Mac의 자동 실행에서는 금고 열기 전 입력 이벤트가 누락돼 새 복구 케이스와 확대된 라이트·다크 케이스를 끝까지 확인하지 못했다. 위 공증 빌드 복원은 실제 앱에서 별도로 진행했다.
- **첫 원격 macOS UI 시험** · 커밋 `eaac08a`를 Apple Silicon `macos-15` 러너에서 Xcode 26.3으로 빌드했다. 앱 빌드 뒤 `testDarkWorkspace()`, `testLightWorkspace()`, `testFailedSaveAndBackupRecovery()` 세 건이 모두 실패했다. XCUITest 명령은 종료 코드 65를 반환했다. [GitHub 작업 로그](https://github.com/jinzer0/vaulta/actions/runs/52970614714/job/164005396601)
- **원격 UI 진단 재실행** · 커밋 `e4f38f9`에서 같은 Swift 시험을 실행해 세 건 모두 실패했다. 라이트·다크 시험은 [마스킹 확인 쿼리](https://github.com/jinzer0/vaulta/blob/e4f38f9dbf58ab15b61b922d1ff722dc40eb88b3/tests/macos-ui/VaultaUITests.swift#L75), 복구 시험은 [두 번째 금고를 여는 도구 막대 메뉴 조회](https://github.com/jinzer0/vaulta/blob/e4f38f9dbf58ab15b61b922d1ff722dc40eb88b3/tests/macos-ui/VaultaRecoveryUITests.swift#L87)에서 실패했다. CI 로그에는 시험 이름과 위치만 출력했다. [진단 작업](https://github.com/jinzer0/vaulta/actions/runs/52972302771/job/164011000820)
- **접근성 조회와 메뉴 수정 후** · 커밋 `02e315c`에서 라이트·다크 시험은 마스킹 확인과 빠른 검색을 지나 [Tab·Space 입력 이후 편집창 확인](https://github.com/jinzer0/vaulta/blob/02e315c79edbbe624f50e648eabd18f683bf92f7/tests/macos-ui/VaultaUITests.swift#L198)에서 실패했다. 복구 시험은 두 합성 금고를 생성하고 쓰기 권한을 제거한 뒤 [읽기 전용 오류 문구 확인](https://github.com/jinzer0/vaulta/blob/02e315c79edbbe624f50e648eabd18f683bf92f7/tests/macos-ui/VaultaRecoveryUITests.swift#L188)에서 실패했다. 일반 검증은 Rust 시험을 통과했고 `KDBX writers` 단계에서 종료 코드 1로 실패했다. [수정본 CI](https://github.com/jinzer0/vaulta/actions/runs/52974040790)
- **러너의 키보드 탐색 활성화 후** · 커밋 `09a1693`에서 라이트·다크 시험 두 건이 통과했다. 빠른 검색으로 고른 항목에서 Tab·Space로 편집을 열고 Escape로 닫은 뒤 Space로 다시 열었다. 복구 시험은 [공통 클릭 함수](https://github.com/jinzer0/vaulta/blob/09a1693fb3d642c49c6f144bfdb0779ee77cd6bb/tests/macos-ui/VaultaRecoveryUITests.swift#L52)에서 실패했다. 이 로그에서 어느 컨트롤을 클릭하던 중인지 확인할 수 없었다. [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52975993455/job/164023258448)
- **같은 커밋의 일반 CI** · Rust, KDBX 도구 비교, 디스크 이미지, Swift, 확장 빌드가 통과했다. Python 3.13에서 `test_unresolvable_helper_preserves_configuration`이 실패해 `release controls`에서 종료 코드 1로 중단됐다. [일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52975993455/job/164023258793)
- **복구 시험의 단축키와 클릭 대기 수정 후** · 커밋 `1432c87`에서 라이트·다크 시험이 다시 통과했다. 복구 시험은 읽기 전용 오류, 초안 유지, 두 금고의 바이트 보존을 확인한 뒤 [공통 클릭 함수](https://github.com/jinzer0/vaulta/blob/1432c870756c40a65db20bf264b4116154bf57a8/tests/macos-ui/VaultaRecoveryUITests.swift#L52)에서 실패했다. 이 지점은 초안 폐기, 백업 복원, 두 번째 금고 선택에서 사용한다. [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52977433289/job/164028078075)
- **같은 커밋의 일반 CI** · Rust, KDBX 코덱·상위 프로젝트 합성 파일, 두 디스크 이미지 시험을 통과했다. `loopback Git`에서 종료 코드 101로 중단됐다. [일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52977433289/job/164028078467)
- **버튼별 클릭 위치를 분리한 원격 UI 시험** · 커밋 `0fff16d`에서 라이트·다크 시험이 다시 통과했다. 복구 시험은 읽기 전용 오류, 초안 및 파일 보존을 확인했다. 다음 버튼을 클릭하기 전 [활성 상태 조회](https://github.com/jinzer0/vaulta/blob/0fff16d18b3d7021d12f64deae9683edb8db3328/tests/macos-ui/VaultaRecoveryUITests.swift#L48)에서 XCTest 접근성 스냅샷 오류가 발생해 끝까지 통과하지 못했다. [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52978853054/job/164032753368)
- **같은 커밋의 일반 CI 통과** · `loopback Git`, KDBX 도구 비교, Swift, 확장 및 네이티브 서비스, Python 3.13 배포 검증과 의존성 검사까지 27개 단계가 모두 통과했다. Python 3.13의 헬퍼 경로 처리 수정도 이 커밋에 포함됐다. [일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52978853054/job/164032752853)
- **복구 실패 위치 확인** · 커밋 `d2ad0f4`에서 라이트·다크 시험이 통과했다. 복구 시험은 읽기 전용 오류, 초안과 두 금고 파일 보존을 확인했고 초안 폐기 확인창까지 열었다. XCTest가 [확인창의 `Discard`를 클릭](https://github.com/jinzer0/vaulta/blob/d2ad0f48bbab44d74fdb3ec4611189edf02fd311/tests/macos-ui/VaultaRecoveryUITests.swift#L178)하는 단계에서 실패했다. [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52980182449/job/164037155318)
- **일반 CI 재통과** · `d2ad0f4`의 일반 작업도 검증 스크립트를 끝까지 통과했다. [일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52980182449/job/164037155032)
- **확인창 버튼 중앙 클릭 시험** · `45c4906`에서 라이트·다크가 통과했다. 복구 시험은 버튼 위치를 사용한 [중앙 클릭](https://github.com/jinzer0/vaulta/blob/45c49069c8e0582be961d05469833f164ed31cd0/tests/macos-ui/VaultaRecoveryUITests.swift#L178)에서도 같은 `Discard` 단계에서 실패했다. [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52981779966/job/164042468458)
- **확인창 범위를 제한한 원격 시험** · `63fb8f0`에서도 라이트·다크가 통과했다. 복구 시험은 읽기 전용 저장 오류, 초안과 양쪽 금고의 보존을 확인한 뒤 [초안 폐기 확인](https://github.com/jinzer0/vaulta/blob/63fb8f0e38b7c3662f7690754e361de06361e92f/tests/macos-ui/VaultaRecoveryUITests.swift#L242)에서 실패했다. 같은 커밋의 일반 CI는 Rust와 두 디스크 이미지 시험을 통과한 뒤 `loopback Git`에서 종료 코드 101로 중단됐다. [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52984081458/job/164050123279) · [일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52984081458/job/164050122961)
- **CLI 터미널 취소 회귀 수정** · 일반 CI에서 `interactive_terminal`이 실패한 뒤 로컬 합성 PTY에서 시그널을 보내도 암호 읽기가 응답하지 않고 터미널 에코가 꺼진 상태로 남는 것을 재현했다. `6fcb824`의 비차단 읽기 수정으로 입력 전·일부 입력 상태의 취소, 에코 복원과 금고 잠금 여부 검사를 확장했다. 독립 취소 시험 300회, 전체 터미널 회귀 시험 5회와 CLI 패키지 시험이 통과했다. [실패한 일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52982920083/job/164046234403) · [수정 후 원격 실행](https://github.com/jinzer0/vaulta/actions/runs/52985307929)
- **빌드 3 커밋의 원격 UI 시험** · `6fcb824`에서 라이트·다크는 통과했다. 복구 시험은 읽기 전용 오류, 초안 및 두 금고의 바이트 보존을 확인한 뒤 [초안 폐기 확인 단계](https://github.com/jinzer0/vaulta/blob/6fcb824359dfa2df3292508df7e7bd75801133da/tests/macos-ui/VaultaRecoveryUITests.swift#L242)에서 종료 코드 65로 실패했다. 당시 로그는 확인창 탐색과 버튼 입력 중 어느 쪽에서 실패했는지 구분하지 못했다. [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52985307929/job/164054234312)
- **빌드 3 커밋의 일반 CI 통과** · `6fcb824`에서 CLI 터미널 회귀를 포함한 Rust 시험, Git·SSH 루프백, Swift, 배포 검증과 나머지 단계를 모두 통과했다. 검증 스크립트의 완료 기록에서 27개 단계를 확인했다. [일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52985307929/job/164054234552)
- **복구 UI 실패 진단** · `2f8898e`에서 확인창 탐색과 버튼 입력의 실패 위치를 분리했다. 공개 로그에는 허용 목록에 있는 고정 경고만 출력한다. Python 로그 시험 11개와 Swift 형 검사, 셸 구문 검사가 로컬에서 통과했다. [GitHub Actions 재검증](https://github.com/jinzer0/vaulta/actions/runs/52986838133)
- **확인창 중복과 Git·SSH 재발** · `2f8898e`의 라이트·다크는 통과했고, 복구 시험은 `Discard` 버튼을 누르기 전 확인창 후보가 둘 이상이라 중단됐다. 일반 CI는 디스크 이미지 시험을 통과한 뒤 `loopback Git`에서 종료 코드 101로 중단됐다. 해당 실행에는 아래 Git·SSH 실패 진단 커밋이 포함되지 않았다. [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52986838133/job/164059332394) · [일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52986838133/job/164059332128)
- **Git·SSH 실패 진단 로컬 검증** · `df347df`에서 지정된 시험 이름만 실패 요약에 표시하고 CLI 자식 시험의 출력이 서로 섞이지 않도록 했다. 루프백 시험 3개와 로그 시험 13개가 통과했다. 시험용 Python 실행 경로를 실패하는 프로그램으로 바꾸면 실제 Cargo 종료 코드 101과 해당 CLI 시험 이름 2개만 출력되는 것을 확인했다. 이 변경을 다음 원격 실행에 포함했다.
- **복구 확인창 후보 처리 및 병렬 재시험** · `a66f61e`에서 제목과 두 버튼을 함께 확인한다. 같은 버튼을 가리키는 후보만 합치며 다른 후보는 중단한다. 이 선택 로직의 회귀 시험을 원격 UI 작업에도 추가했다. 이 Mac의 Rust 1.101.0·Python 3.9.6·asyncssh 2.21.1에서는 Git·SSH 시험 3개가 10회 연속 통과했다. 이 Mac의 실제 복구 UI 시험에서는 생성 단축키가 입력됐지만 화면이 열리지 않았다. 버튼으로 시작한 별도 진단에서는 생성 화면이 열렸고 합성 경로를 입력하는 동안 예상 102자 중 44자만 전달됐다. 두 로컬 실행은 복구 확인창에 도달하지 못했다. [GitHub Actions 재검증](https://github.com/jinzer0/vaulta/actions/runs/52988634176)
- **입력 소스 대조** · 위 로컬 실행의 활성 입력 소스는 두벌식 한글이었다. ABC에서 같은 `a66f61e` UI 시험을 재실행하자 생성 단축키, 경로 입력, 금고 생성과 검색 화면 진입이 통과했다. 다음 항목 생성 단축키 뒤 편집 화면이 열리지 않아 시험이 종료됐다. 종료 후 기존 입력 소스로 복귀했다. 이 Mac에서 Python 3.13.18·asyncssh 2.21.1로 Git·SSH 시험 3개를 추가로 10회 실행했으며 모두 통과했다.
- **원격 확인창 회귀 시험 실행 수정** · `a66f61e`의 원격 UI 작업은 앱을 빌드한 뒤 명령줄 회귀 시험에서 `XCTestCore.framework` 로드 오류로 종료됐다. `f8ce784`에서 창 후보 선택 로직을 XCTest 의존 없이 빌드한다. Command Line Tools와 전체 Xcode에서 회귀 시험을 각각 통과했고, XcodeGen이 만든 UI 시험 대상도 빌드됐으며 로그 시험 13개가 통과했다. [실패한 UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52988634176/job/164065322138) · [재검증](https://github.com/jinzer0/vaulta/actions/runs/52989278193)
- **로컬 복구 XCUITest 통과** · ABC에서 항목 생성만 도구 막대 ‘New Entry’ 버튼으로 바꾸자 편집 화면이 열렸다. 읽기 전용 저장 실패, 초안과 두 금고의 보존, 폐기 확인과 백업 복원을 통과했다. 복원 직후 선택한 백업과 첫 금고의 바이트가 일치했고 두 번째 금고의 바이트도 유지됐다. 앱 재실행 후 두 금고에서 복원 데이터와 기존 데이터를 다시 확인했다. 시험은 186.534초, 종료 코드 0이었다. 시험 소스와 로컬 커밋 `c76d7cf`의 분리된 소스가 동일함을 대조했다. 라이트·다크 케이스에는 항목 생성 단축키가 포함된다. 시험 뒤 입력 소스를 원래대로 돌렸다.
- **실제 APFS 공간 부족 GUI 시험 준비** · 전용 128 MiB 볼륨에 실제 앱으로 합성 금고를 만들고 초안을 편집했다. 첫 실행에서는 XCUITest 프로세스가 볼륨에 채움 파일을 만들지 못했다. 두 번째 실행에서는 채움을 외부 프로세스로 분리했지만, XCTest가 볼륨 밖에 준비한 임시 폴더에도 동기화 파일을 쓸 수 없었다. 두 시험 모두 앱 저장 전에 중단했고 볼륨을 분리하고 입력 소스를 복원했다.
- **실제 APFS 공간 부족 GUI 시험 통과** · XCTest의 자체 임시 홈에서 신호를 주고받고 외부 프로세스가 전용 128 MiB APFS 볼륨에서 실제 `ENOSPC`를 확인했다. 앱은 공간 확보 후 다시 저장하라는 메시지를 표시했다. 실패 전후 암호화 파일의 바이트와 inode가 같았고 편집 초안이 유지됐다. 공간 확보 후 재저장, 잠금, 금고 재열기와 저장한 항목 검색을 모두 확인했다. 시험 종료 코드는 0이었다. 입력 소스를 원래대로 돌리고 전용 볼륨을 분리했다.
- **공간 부족 GUI 회귀 시험 자동화** · `febbc22`에서 `scripts/test-disk-full.sh --apfs --ui`를 추가했다. 최종 코드를 이 Mac에서 실행해 `testRealAPFSSpaceFailureAndRetry()`가 통과했고, 확인한 시험 이미지만 분리한 뒤 입력 소스를 복원했다. 기본 HFS+ 시험과 로그·볼륨 연결 시험 16개도 통과했다. 기본 UI 실행은 기존 세 케이스를 선택한다.
- **원격 XCUITest 3개 통과** · `f8ce784`의 macOS 15·Xcode 26.3에서 실제 라이트, 다크, 저장 실패와 백업 복구 시험을 모두 통과했다. XCTest 없이 실행하는 확인창 선택 회귀 시험도 통과했다. [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52989278193/job/164067476437)
- **공증 빌드 7의 APFS UI 시험 준비** · `scripts/test-disk-full.sh --apfs --ui --exact-app 경로`로 서명된 앱을 번들 URL로 열도록 했다. Xcode의 `build-for-testing`으로 해당 시험을 컴파일했다. 전용 APFS 이미지를 붙인 별도 시험에서 Xcode 실행을 기록용 스텁으로 바꾸고 실제 공증 번들 경로, APFS 장치와 지정한 한 시험의 인자 전달, 이미지 분리 및 앱 서명 유지를 확인했다. 같은 Mac에서 실제 APFS·HFS+의 비GUI 저장·재시도·원복도 통과했다. 공증 앱의 GUI 실행은 실기기 시험에 남아 있다. [시험 명령](../tests/macos-ui/README.md)
- **공증 빌드 10의 실제 APFS GUI 공간 부족** · 이 Mac에서 검증된 ZIP을 새로 풀고 `scripts/test-disk-full.sh --apfs --ui --exact-app …`을 실행했다. 전용 128 MiB APFS 이미지의 공간을 실제로 채운 뒤 저장 실패 문구, 원본 암호화 파일의 바이트와 inode 및 편집 초안 보존을 확인했다. 공간 확보 후 재저장과 금고 재열기, 새 항목 검색이 통과했다. 시험 볼륨을 분리했고 앱 서명도 재검사했다.
- **공증 빌드 7 CLI의 실제 APFS 공간 부족** · 서명된 ZIP에서 추출한 CLI와 동일 제품 소스의 서비스로 128 MiB APFS 이미지의 합성 금고에 3 MiB 첨부를 저장했다. 실제 `ENOSPC`까지 공간을 채운 상태에서 편집과 백업 복원이 각각 종료 코드 6으로 실패했다. 두 실패 모두 설치 금고의 바이트와 inode를 보존했다. 공간 확보 후 편집과 복원을 각각 재시도해 성공했고, 복원본이 선택한 백업과 바이트 단위로 일치하며 원래 항목 ID와 값도 유지됨을 확인했다. 시험 이미지는 분리했다.
- **APFS 도우미의 공증 앱 경로 인식** · 기존 도우미가 임시 Xcode 빌드 경로만 찾던 문제를 수정했다. 정확한 앱 번들을 검증하고 정규화한 실행 파일 경로와 일치하는 프로세스만 찾는다. 서명한 별도 시험 실행 파일을 경로 별칭으로 지정해, 실제 APFS 이미지에서 도우미가 프로세스를 찾고 `ENOSPC`까지 채운 뒤 공간을 돌려주고 이미지를 분리하는 흐름을 확인했다. 이 실행에서 Xcode 호출은 시험 코드로 대체했다. 공증 빌드의 실제 APFS GUI 시험은 남아 있다.
- **APFS GUI 시험을 추가한 뒤 원격 XCUITest 재통과** · `c71f877`에서 기본 UI 작업은 실제 라이트, 다크, 저장 실패와 백업 복구 시험 세 건을 다시 통과했다. 확인창 선택 회귀 시험도 통과했다. APFS 공간 부족 GUI 시험은 앞서 이 Mac의 별도 실행으로 확인했다. [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52992546353/job/164078527808)
- **같은 커밋의 일반 CI 통과** · `c71f877`의 일반 작업을 완료한 로그에서 APFS·HFS+ 공간 부족, 루프백 Git, KDBX 호환성, 오프라인 Swift 세션, 배포 검사, 브라우저 호스트 통합, Rust 의존성 검사와 전체 완료 문구를 확인했다. [일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52992546353/job/164078527203)
- **배포 로그 변경 뒤 원격 재검증** · `b4b48ec`의 UI 작업은 다시 통과했다. 일반 작업은 `loopback Git` 단계에서 종료 코드 101로 실패했다. 완료된 로그의 허용 목록에서 `vault_git_remote`를 확인했고 세부 원인은 아직 확인 중이다. [전체 실행](https://github.com/jinzer0/vaulta/actions/runs/52992977929)
- **Git 실패 진단 세분화** · `vault_git_remote`에 준비, 첫 인증, 승인 중 잠금, 잠금 상태, 재열기 뒤 인증의 고정 단계를 추가했다. CI 요약은 실패한 libtest 결과 블록에서 허용 목록의 단계와 오류 분류만 읽는다. 이 Mac의 정상 루프백은 통과했고 시험 프로세스의 시작 실패를 주입하면 종료 코드 101과 `approved remote / approval mismatch`를 재현했다. 이전 원격 실패의 세부 원인은 별도 확인이 필요하다.
- **동일 커밋의 전체 원격 검증 통과** · `f8ce784`에서 일반 macOS 작업과 UI 작업이 모두 통과했다. 일반 작업은 Git·SSH 루프백, KDBX 호환성, Swift, 확장 빌드와 라이선스 고지 검사를 포함한다. [전체 실행](https://github.com/jinzer0/vaulta/actions/runs/52989278193)
- **일반 CI 재통과** · `a66f61e`에서 Git·SSH 루프백을 활성화한 일반 작업과 전체 검증 스크립트가 통과했다. macOS 앱에 새로 포함한 고지와 배포 검사를 포함한 실행이다. 같은 커밋의 UI 작업은 앞에 기록한 XCTest 런타임 오류에서 멈췄다. [일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52988634176/job/164065322588)

## 병렬 재검증

- **공증 빌드 8** · M1 통합 커밋 `39a751c`에서 빌드했다. Apple 공증 `Accepted`, 티켓 첨부, 배포 ZIP 재추출, 엄격한 Developer ID 서명·Gatekeeper·`syspolicy_check distribution` 및 변조 거부를 확인했다. ZIP SHA-256은 `1cfea45268449716dab5e09d5982f15ddc91ba112d35eb91096ab1522d1d984b`다.
- **7→8 고정 ZIP 업데이트** · 개별 재추출본으로 시험 프로세스의 IP 송신을 차단하고 빌드 8 교체와 티켓 변조 뒤 빌드 7 원복을 확인했다. 원본 앱과 인접 합성 금고 파일을 대조했다. 재추출한 빌드 8의 서명된 보조 도구와 현 소스의 시험 서비스에서 브라우저·CLI·OpenSSH 요청이 잠금 뒤 취소되고 새 요청이 승인되는 것도 확인했다. 깨끗한 macOS 환경의 Finder 첫 실행과 GUI 복구는 별도다. [업데이트 검증](updates.md)

- **공증 빌드 9** · 브라우저 연결 때 원래 금고만 열려 있는지 승인창 등록과 토큰 전달 시점에 확인한다. 수정 전후 회귀 시험과 네이티브 호스트 통합 시험을 실행했고 워크스페이스 시험 113개가 통과했다. 소스 `e1d9db7fcfcef7be1f069a182c4de5968e007821`를 Developer ID로 서명하고 Apple 공증 `Accepted`, 티켓 첨부, ZIP 재추출, Gatekeeper·`syspolicy_check distribution` 및 변조 거부를 확인했다. ZIP SHA-256은 `6bdf1d925f0113453330b5c314a04817450712fe735532d02ca2b227a7b34fb2`다. 재추출한 서명 도구와 동일 소스의 시험 서비스에서 브라우저·CLI·OpenSSH 승인 취소와 재승인을 확인했다. [해당 소스 CI](https://github.com/jinzer0/vaulta/actions/runs/53006219261)
- **1→2 및 8→9 고정 ZIP 재검증** · 빌드마다 새 격리 경로에 풀고 업데이트 시험 프로세스와 자식의 IP 송신을 차단했다. 두 업데이트가 완료됐고, 교체 후 시험용 티켓을 변경하자 각각 1과 8로 돌아왔다. 원본 배포물과 인접 합성 금고도 보존됐다. [실기기 시험지](device-checks.md)
- **공증 빌드 10** · 소스 `79485d812caabd532b73692f5db49c7ebd1d4450`에서 최근 사용 목록의 정렬과 생성기 종류별 설정을 수정했다. Developer ID, Apple 공증 `Accepted`, 티켓 첨부, ZIP 재추출, Gatekeeper와 배포 검사를 통과했다. ZIP SHA-256은 `7a43862da3d332b0a60f3f0162c54b9ac29e0d52e9d570f807f1523c1658b4b0`이다. 시험 프로세스의 IP 송신 차단 상태에서 9→10 교체와 티켓 변경 후 9 원복, 인접 시험 금고와 원본 보존을 확인했다. 같은 공증 ZIP의 보조 도구와 합성 서비스로 브라우저·CLI·OpenSSH 승인 취소와 재승인도 확인했다. [해당 소스 CI](https://github.com/jinzer0/vaulta/actions/runs/53007040057)
- **브라우저 자동 시험 보강** · 합성 브라우저 API로 실제 백그라운드 핸들러를 실행했다. 다단계 로그인에서 선택이 119,999 ms까지 유지되고 120,000 ms에 사라졌다. 같은 출처의 제한 경로가 다를 때 항목 제안·네이티브 검색·폼 검사가 발생하지 않았다. 확장 단위 시험 12개와 타입 검사가 통과했다. [회귀 시험](../apps/extension/tests/policy.test.ts)
- **빌드 9→10 실기기 키트** · `Vaulta-M1-build9-10-offline-pinned-kit.zip`의 SHA-256은 `cd5c6fca10faa300a1f2e5976c1140d576b4c0c186b7b40d1be020896a0e23df`다. 키트를 재추출해 `--check-kit --pair 9-10`을 통과했다. 키트의 업데이트 시험 프로세스에서 IP 송신을 차단하고 9→10 교체와 티켓 변경 뒤 9 원복을 확인했다. 같은 배포 ZIP을 사용한 별도 시험에서는 교체와 배포 검사가 끝난 직후 `SIGTERM`을 보내 종료 코드 143과 원래 빌드 9, 서명, 인접 합성 금고 보존을 확인했다. [실기기 시험지](device-checks.md)
- **빌드 10 소스 CI** · 공증본 소스 `79485d8`의 일반 macOS 작업과 UI 작업이 모두 성공했다. [GitHub Actions](https://github.com/jinzer0/vaulta/actions/runs/53007040057)
- **빌드 8→9 실기기 키트** · `Vaulta-M1-build8-9-offline-pinned-kit.zip`의 SHA-256은 `a6e28f21d38ddaac4d15f600417145d70c8abb0d17ef87e063b5e4bcec9407aa`다. 키트를 재추출해 `--check-kit --pair 8-9`를 통과했다. 파일을 변경하고 키트 목록의 해시를 다시 계산한 사본은 배포 ZIP 고정값과 일치하지 않아 거부됐다. 키트의 도구로 시험 프로세스 IP 송신 차단 상태에서 8→9 교체와 8 원복을 재현했다. 기본 경로가 있는 이 Mac에서는 첫 실행용 `--stage`가 ZIP을 풀기 전에 중단됐다. [실기기 시험지](device-checks.md)
- **배포 ZIP** · 공증 빌드 1과 2를 각각 새 디렉터리에 풀었다. `check-release.sh`로 두 빌드의 Developer ID 서명, 첨부 티켓과 Gatekeeper 승인을 다시 확인했다. 이 Mac에서 Apple 신뢰 평가를 허용한 상태의 결과다.
- **실기기 키트와 오프라인 자동 시험** · 키트를 새 위치에 풀어 `--check-kit`으로 빌드 두 개, 해시와 실행 권한을 검증했다. 네트워크를 차단한 합성 Swift 프로세스 세 개의 금고 흐름과 임시 설치 위치의 업데이트 회귀 시험 9건이 통과했다. 이 Mac에는 기본 경로가 남아 있어 오프라인 Finder 첫 실행과 실제 공증 빌드의 오프라인 교체·원복은 진행할 수 없었다.
- **공증 빌드 7 CLI 진단과 통합 로그** · 서명된 CLI와 빌드 7과 같은 소스의 시험 서비스를 별도 합성 프로필에서 실행했다. 틀린 비밀번호(6), 승인 거부와 읽기 전용 쓰기(4), 잘못된 입력·설정(2), IPC 연결 불가(5), 닫힌 출력 파이프(7)에서 종료 코드와 오류 출력을 확인했다. CLI 출력과 시험 서비스의 오류 출력에 합성 비밀값이 없었다. 시험 서비스가 남긴 공개 표식으로 통합 로그 수집을 대조했다. 해당 시간과 12개 CLI PID를 제한해 조회했으며 CLI 이벤트는 0건이었다. 수집한 시험 서비스 이벤트에서도 합성 비밀값이 발견되지 않았다.
- **공증 빌드 7 CLI 충돌 보고서** · 잠금 해제 승인을 기다리던 일회용 CLI 시험 프로세스에 `SIGABRT`를 보냈다. PID·실행 파일·종료 신호가 일치하는 macOS 충돌 보고서에서 합성 비밀번호를 찾지 못했고, 금고의 암호화된 바이트는 유지됐다. 해당 시험 보고서를 검토 후 삭제했다.
- **공증 빌드 7 CLI 가상 터미널** · 서명된 CLI로 실제 가상 터미널 시험을 실행했다. 비밀번호 에코 차단, 빈 입력·오답·EOF·취소, `SIGINT`·`SIGTERM`·`SIGHUP` 아홉 경우 후 터미널 원복과 잠금 유지, 재인증, 예전 금고 선택 거부와 선택한 사용자명만 파이프로 전달을 확인했다. 새 승인 응답은 일회용 시험 서비스가 보냈다. [가상 터미널 시험](../crates/vault-cli/tests/terminal.py)
- **공증 빌드 4 CLI 평문 검사** · macOS 27.0에서 새로 풀어 서명을 검사한 CLI를 별도 홈과 빈 IPC 디렉터리에서 실행했다. 표준 입력으로 합성 비밀번호를 받은 `unlock`은 앱 연결 불가로 종료 코드 5를 반환했다. 표준 출력은 비었고 오류 메시지에 합성 값은 없었다. 같은 시간대에 별도 공개 시험 표식이 macOS 통합 로그에 수집됐고 CLI PID의 로그 조회는 성공했으며 수집된 CLI 이벤트는 0건이었다. 다른 CLI 경로와 충돌 보고서는 아직 검사하지 않았다.
- **공증 빌드 4 CLI와 실제 서비스** · 같은 서명 CLI를 앱의 `VaultService`를 실행하는 별도 시험 프로세스에 연결했다. 합성 금고 생성과 잠금, 승인 거부(4)와 틀린 비밀번호(6) 뒤 잠금 유지, 올바른 비밀번호로 재열기와 재잠금을 통과했다. 실패 응답의 표준 출력은 비었고 승인 텍스트와 CLI 출력에 합성 비밀번호가 없었다. CLI와 서비스 PID에 해당하는 통합 로그 이벤트 1건에도 합성 비밀번호가 없었다. 시험 코드가 승인 응답을 보냈으며 데스크톱 승인 창과 충돌 보고서는 별도다.
- **공증 빌드 4 CLI의 두 금고 데이터 작업** · 같은 서비스에 연결해 합성 항목 두 건과 이진 첨부 두 개를 내보냈다. 중복 병합은 추가 0건으로 반환했고 암호화 파일을 재기록한 뒤에도 항목과 첨부 내용은 같았다. 같은 ID의 제목을 수정한 뒤 병합을 시도하면 종료 코드 6을 반환했고 수정본의 바이트가 유지됐다. 두 번째 금고에서는 가져온 항목이 새 ID를 받았다. 첫 번째 금고의 백업을 두 번째에 복원하려는 요청은 거부됐다. 올바른 금고를 복원한 뒤 첫 번째 금고는 백업과 바이트가 같았고 두 번째 금고의 파일은 그대로였다. 두 금고의 항목 제목·사용자명·ID·첨부파일 전체 바이트와 두 번째 금고의 기존 항목을 다시 대조했다. 승인은 시험 코드가 처리했다.
- **공증 빌드 4 CLI의 출력 중 잠금과 필드 승인** · 실제 OS 파이프에서 2 MiB 합성 첨부 출력을 멈춰 16 KiB가 대기한 상태로 금고를 잠갔다. 파이프를 비우기 전에 재인증한 뒤에도 기존 요청은 6번 모두 16 KiB에서 종료 코드 3으로 중단됐다. 새로 승인한 요청은 정상 실행에서 2 MiB를 모두 전송했다. 동시 시험에서는 별도 재승인 요청이 간헐적으로 종료 코드 5를 반환했고, 계측한 한 건에서는 1,105,920바이트를 전달한 뒤 중단됐다. 이때 서비스는 계속 실행됐고 바로 뒤 상태 조회는 성공했다. 별도로 선택한 사용자명만 JSON과 템플릿에 전달되고, 선택하지 않은 비밀번호의 템플릿 참조와 개인 키 요청은 거부되며, 비밀번호는 별도의 승인 뒤 반환되는 것을 확인했다. 시험 코드가 승인 응답을 보냈다.
- **macOS IPC 실패 재현과 수정** · 계측용 CLI로 첨부 출력 중의 상태 조회에서 응답 수신 타임아웃을 설정하다 `EINVAL(22)`가 발생하는 것을 확인했다. 이 Mac의 Unix 소켓 대조 시험에서는 서버가 응답을 쓰고 닫으면 대기 중인 바이트를 읽을 수 있었지만, 닫힌 뒤 타임아웃을 변경하면 오류 22가 반환됐다. 클라이언트에서 응답 타임아웃을 요청 프레임 전송 전에 설정하도록 옮겼다. 새 회귀 시험은 세 개의 독립 연결 환경에서 즉시 응답하는 상태 조회를 각 2,048회 수행한다. 수정 전에는 오류 22를 재현했고 수정 후에는 IPC 시험 4개가 통과했다. 수정한 로컬 계측 빌드의 세 병렬 실행에서도 잠금 뒤 기존 출력의 중단을 확인했고 재승인한 2 MiB 전송 15건이 모두 바이트 단위로 일치했다.
- **브라우저 통합** · 일회용 프로필에서 Playwright Chromium 24건, Firefox 16건, Chromium의 네이티브 호스트·Swift 서비스 6건이 통과했다. Firefox는 Chromium에 한정된 8건을 건너뛰었다. 설치된 Firefox 162.0.2에서 임시 확장을 사용한 합성 호스트와 실제 네이티브 서비스 시험 두 건도 통과했다. 브라우저 스토어 배포본 검증은 남아 있다.
- **공증 빌드 5 네이티브 호스트** · 재추출한 서명 `native-host`의 바이트를 그대로 시험 위치에 복사했다. 일회용 Chromium에서 확장과 실제 `VaultService`의 통합 시험 6건이 통과했다. 로컬 RP의 패스키 두 유형, 페어링·로그인·OTP, 가입·변경과 재열기, 잠금·이동 때 승인 취소, 카드·주소의 선택 필드 입력을 확인했다. 설치된 Firefox의 헤드리스 서비스 시험에서도 페어링·입력·잠금·연결 해제를 통과했다. 시험 시작 전에 검증용 도메인 권한을 복사본에 부여했고 승인은 Swift 시험 코드가 처리했다. 별도 임시 홈에서 Chrome·Chromium·Edge·Brave·Vivaldi·Firefox 구성의 등록·해제와 호스트 경로를 대조했다.
- **공증 빌드 7 네이티브 호스트** · 재추출한 빌드 7의 `native-host`를 그대로 복사해 서명과 바이트 일치를 다시 확인했다. 두 제출 ZIP의 전체 파일이 재추출본과 일치했다. 빌드 7과 동일한 제품 소스에서 다시 빌드한 release FFI와 연결해 Chromium 서비스 시험 6개와 설치된 Firefox 162.0.2의 헤드리스 서비스 시험이 통과했다. 일회용 프로필에서 시험용 도메인 권한을 사용했고 Swift 시험 코드가 승인을 처리했다. 공증 앱과 동일한 제출본으로 6종 브라우저의 호스트 등록·해제, 고지 포함, 틀린 팀 ID와 변조한 복사본 거부를 확인했다. 실제 앱의 승인창과 스토어 서명본은 실기기 검증 항목에 남아 있다.
- **IPC 수정 후 Git·SSH 루프백** · `27fd88f`와 동일한 소스의 최적화 구성에서 `git_remote`, `vault_git_remote`, `vault_certificate_after_reopen`을 실행해 세 건이 모두 통과했다. 진단을 보강한 이전 커밋 `d72c3cc`의 일반 macOS 작업과 XCUITest 작업도 통과했다. [이전 원격 실행](https://github.com/jinzer0/vaulta/actions/runs/52994805493)
- **Git 루프백 종료 순서** · `27fd88f` 원격 재실행에서 UI 작업은 통과했고 일반 작업의 `vault_certificate_after_reopen`이 실패했다. 이 Mac에서 두 CLI 시험을 병렬로 반복하자 인증서 시험과 일반 Git 시험에서 각각 Git의 SIGPIPE를 재현했다. 루프백 서버가 참조 목록을 보낸 직후 채널을 닫던 코드를, Git 클라이언트의 프로토콜 v0 종료 패킷을 받은 뒤 닫도록 수정했다. 이후 같은 Mac에서 루프백 세 시험이 통과했다. 인증서 시험의 고정 단계와 오류 분류만 표시하는 진단도 추가했다. 합성 실패는 `valid certificate remote / approval mismatch`로 나왔고 로그 시험 16개가 통과했다. [원격 실행](https://github.com/jinzer0/vaulta/actions/runs/52996665098) · [Git 프로토콜](https://git-scm.com/docs/gitprotocol-pack)
- **SSH 거부 시험 판정** · 유효한 인증서로 첫 연결을 성공시킨 후 만료 인증서 시험에서 서버 역할의 프로세스를 시작 전에 종료했다. 전에는 오류 코드가 있다는 이유로 통과했다. 수정 후에는 정상 Git 접속이 반환한 OpenSSH 공개키 인증 거부와 빈 응답을 확인한다. 만료 인증서의 `ssh-add -L`은 빈 에이전트 응답과 종료 코드 1을 요구한다. 정상 루프백 세 시험은 통과했고, 서버 시작 실패는 `expired certificate remote` 단계에서 실패했다.
- **빌드 5 소스의 원격 재검증** · 제품 코드가 `27fd88f`와 동일한 `0956163`에서 일반 검증 작업이 통과했다. UI 로그에서 라이트·다크·복구 XCUITest 3개가 모두 통과한 것을 확인했다. [전체 실행](https://github.com/jinzer0/vaulta/actions/runs/52997084055)
- **앱 번들 CI 진단** · `279aa6d`에서는 UI가 통과했고 일반 작업이 `UniFFI and app bundle`에서 종료 코드 1로 중단됐다. 당시 로그에 세부 실패 지점은 없었다. 앱 빌드가 실패하면 Rust·UniFFI·Swift 빌드, 의존성 고지, 서명, 게시 등 해당 단계만 기존 종료 코드와 함께 기록하도록 수정했다. 실패를 주입한 시험에서 서명 검증 단계가 기록되고 이전 앱과 그 내용이 보존됐다. 로그는 허용 목록에 있는 마지막 단계 표시만 출력한다. [원격 실행](https://github.com/jinzer0/vaulta/actions/runs/52997988431)
- **앱 번들 조립과 되돌리기** · 새 작업 트리에서 실제 앱 조립과 엄격한 서명 검증, Apache-2.0 및 의존성 고지 포함 검사를 통과했다. 서명 검증 명령을 종료 코드 29로 실패시키자 기존 앱의 inode, CDHash와 서명이 보존됐다. 게시와 복원이 모두 실패할 때 이전 앱을 준비 경로에 남기는 시험, SIGTERM으로 게시가 중단된 경우 이전 앱을 복원하는 시험, 정리 실패를 보고하는 시험을 포함해 빌드·로그 시험 25개가 통과했다.
- **Git 종료 순서 및 확장 고지의 원격 검증** · Git 루프백 수정 `961575a`와 확장의 Unicode 고지 추가 `f1c6e11`은 각각 일반 macOS와 UI 작업을 통과했다. [Git 수정 CI](https://github.com/jinzer0/vaulta/actions/runs/52998918539) · [확장 고지 CI](https://github.com/jinzer0/vaulta/actions/runs/52999245445)
- **SSH 거부 판정과 확장 고지 수정의 CI** · `e41490c`의 일반 macOS와 UI 작업이 모두 통과했다. 완료된 UI 작업 로그에서 `testLightWorkspace`, `testDarkWorkspace`, `testFailedSaveAndBackupRecovery`가 모두 통과한 것을 확인했다. [전체 실행](https://github.com/jinzer0/vaulta/actions/runs/52999609467) · [UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52999609467/job/164102224875)
- **빌드 7 소스의 원격 검증** · `4a81f0e`의 일반 검증과 UI 작업이 모두 통과했다. 이 소스에서 공증 빌드 7을 만들었다. [전체 실행](https://github.com/jinzer0/vaulta/actions/runs/52998273260)
- **잠금 뒤 세 연결의 승인 취소** · 공증 빌드 7 ZIP을 새로 추출한 `native-host`와 CLI, 이 Mac의 `ssh-add -T`를 빌드 7과 소스가 같은 release FFI의 한 합성 금고에 연결했다. 각 승인 요청이 서비스에 도달한 시점에 `lockAll`을 호출했다. 재인증한 뒤 이전 승인 ID를 다시 보내도 브라우저 필드, CLI 표준 출력, SSH 서명이 전달되지 않았다. 브라우저의 이전 페어링으로 다시 채우려는 요청도 거부됐다. 새 승인 뒤에는 세 경로가 다시 동작했다. 이 시험을 자동 검증 스크립트에 추가했다. 실제 화면 잠금과 각 작업의 전달 중 잠금은 실기기 시험지에 남긴다. [연결 시험](../tests/offline/connector-locks.py)
- **IP 연결 차단 상태의 공증 빌드 7 도구** · 시험 프로세스와 자식에서 IPv4·IPv6 TCP 연결이 거부되는 것을 각기 확인했다. 전용 Unix 소켓으로 공증 CLI·브라우저 호스트와 이 Mac의 OpenSSH가 빌드 7 소스의 서비스에 연결됐다. 승인 대기 중 잠금·재인증 후 이전 요청이 모두 취소됐고 새 승인으로 다시 동작했다. 공증 CLI는 병합 충돌에서 원본을 보존했고, 첨부·항목 ID 복원과 선택 필드만 전달하는 검사도 통과했다. 잠금 전 첨부 전송은 이미 버퍼링된 16 KiB에서 중단됐고 새 승인으로 2 MiB를 모두 전달했다. `verify.sh`에 IPv4·IPv6 연결 차단 확인을 추가했다. 기기 전체와 시스템 데몬의 통신은 이 시험의 범위 밖이다.
- **잠금 뒤 브라우저 응답과 SSH 서명 전달 거부** · Chromium에서 재추출한 공증 빌드 7의 `native-host`와 같은 소스의 release FFI를 연결했다. 실제로 승인된 채우기 응답을 확장이 처리하기 전에 보류하고 금고를 잠근 뒤 다시 열었다. 응답을 풀어도 사용자명과 비밀번호 입력란은 비어 있었고 이전 페어링이 거부됐다. 재페어링하고 새로 승인한 요청은 정상 입력됐다. Chromium 서비스 통합 7개도 통과했다. 별도 Rust 시험에서 실제 VaultService의 SSH 에이전트가 서명을 만든 뒤 소켓에 쓰기 전 보류했다. 금고를 잠그고 재인증한 뒤 전송을 재개하자 `ssh-add -T`가 에이전트 서명 거부를 보고했고, 새로 승인한 서명은 성공했다. [브라우저 시험](../apps/extension/tests/service.spec.ts) · [SSH 시험](../crates/vault-ffi/src/tests.rs)
- **Auto-Type 자동 시험** · Swift 6건과 Rust 6건이 통과했다. 전역·항목별 시퀀스, 대상 확인, 모의 포커스 이탈·금고 잠금 시 입력 중단, 만료된 승인 거부를 확인했다.
- **공증 빌드 10의 실제 화면 잠금 Auto-Type** · 합성 사용자명 1,200자가 지정한 A와 B에 각각 완전히 전달되는 것을 대조했다. 빈 B를 대상으로 다시 입력을 시작하고 사용자 승인 후 Apple 메뉴의 화면 잠금을 실행했다. macOS 잠금·해제 이벤트가 기록됐고, 잠금 시 B에는 합성 접두부 7자만 있었다. 잠금 해제 뒤 서명 CLI로 열린 금고가 없음을 확인했다. 화면 전환 구간에 합성값과 다른 문자가 섞여 원문을 삭제했다. B를 비우고 금고를 다시 연 뒤 같은 B에 초점이 유지된 18.7초 동안 입력이 재개되지 않았다. 창 전환으로 연속 관찰 26초는 채우지 못했다.
- **공증 빌드 10 Auto-Type 화면 잠금 재시험** · 이 Mac에서 잠금 없는 대조 실행은 B 창에 합성 사용자명 1,200자를 26.738초에 전달했다. 별도 승인 뒤 실제 macOS 화면을 한 번 잠갔을 때 B에 19자가 기록됐고 A는 비어 있었다. 화면 해제 후 공증 CLI로 잠긴 금고를 확인했고, 같은 합성 금고 파일을 다시 열고 B에 초점을 유지했다. 기록 간격과 금고 상태 표본을 함께 확인한 연속 33.745초 동안 입력 재개가 없었다. 잠금 이벤트 뒤 입력과 입력 간섭은 모두 0건이었다. [자동 판정과 재현 절차](../tests/macos-ui/README.md#auto-type-during-a-macos-screen-lock)
- **Auto-Type 화면 잠금 알림** · 실제 `VaultService`를 사용하는 Swift 시험에서 첫 글자 전송 직후 시험 프로세스 안에 화면 잠금 알림을 보냈다. 전송이 첫 글자에서 멈췄고 두 금고 세션, 승인 대기 중인 동작과 전용 시험 클립보드가 모두 초기화됐다. 같은 스위트의 시스템 이벤트 7개 경우와 포커스·금고 잠금 시험이 통과했다.
- **공증 빌드 2의 Auto-Type** · 사용자가 시험본에 손쉬운 사용 권한을 부여했다. 입력을 기록하는 시험 앱의 A·B 창 두 개를 찾았고, 승인 취소 때는 두 창 모두 비어 있었다. 정상 실행해 이미 활성 상태인 수신 앱으로는 전역 시퀀스가 B에 사용자명·Tab·비밀번호 39바이트를, 항목별 시퀀스가 A에 사용자명 19바이트를 정확히 전달했다. 각각 다른 창은 비어 있었다. 수신 앱이 비활성 상태로 바뀐 뒤의 승인에서는 동작이 중단됐고 두 창에 추가 입력이 없었다. [기기 시험](device-checks.md)
- **Auto-Type 전환 수정과 재시험** · 커밋 `cefccba`의 로컬 Developer ID 서명 시험본에서 승인 직전 비활성 상태였던 수신 앱이 다시 활성화됐다. 지정한 B에 사용자명 19바이트만 추가됐고 A의 기록은 그대로였다. 입력 도중 동일 프로세스의 B로 포커스를 바꿔 유지하자 A는 이미 전달된 4바이트에서 멈췄고 B에는 아무 내용도 기록되지 않았다. 수정본에서 Swift 승인·포커스·금고 잠금 시험 2건도 통과했다. 이 수정은 공증 빌드 1·2 이후의 코드다. 실제 macOS 화면 잠금과 해제는 남아 있다. [수정 커밋](https://github.com/jinzer0/vaulta/commit/cefccba6c443c002e3fb650d5b875c3a8c283a0a)
- **공증 빌드 3의 Auto-Type** · 재추출한 배포본에서 화면 자동화로 승인한 두 번은 동작이 중단됐고 수신 기록이 0바이트였다. 사용자가 같은 합성 시험의 승인을 직접 눌렀을 때 비활성 수신 앱이 다시 활성화됐고 B에 사용자명 19바이트만 전달됐다. A는 비어 있었다. 시험 후 합성 금고를 잠그고 두 시험 앱을 종료했다.
- **원격 일반 검증** · 첫 실행은 Rust와 Swift 시험을 지나 `release controls`에서 종료 코드 1로 실패했다. CI에서 생성된 KDBX 호환성 표 60행은 검토본과 일치했고, 같은 표를 사용해 이 Mac에서 다시 실행한 `release controls` 시험 42개는 모두 통과했다. 진단 커밋 `e4f38f9`의 일반 검증은 Rust 시험 단계에서 종료 코드 101로 실패했다. 두 원격 작업은 실패한 개별 시험 이름을 공개 로그에 남기지 않았다. [첫 일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52970614714/job/164005396306) · [두 번째 일반 작업](https://github.com/jinzer0/vaulta/actions/runs/52972302771/job/164011001129)

## 확장 배포 고지 검증

커밋 `459695a`에서 Chrome·Firefox 제출 ZIP과 Firefox 검토용 소스 ZIP을 준비했다. 소스 ZIP을 새 위치에 풀어 잠금 파일로 의존성을 설치한 뒤 빌드했고, 두 제출 ZIP에 들어 있는 파일 7개씩이 바이트 단위로 일치했다. Chrome은 이전 제출용 ZIP과 파일 내용이 같고 Firefox는 설치 데이터 고지로 매니페스트만 달라졌다. 세 ZIP의 SHA-256과 소스 커밋을 같은 배포 폴더에 기록했다. 수정한 매니페스트는 Firefox 162.0.2의 일회용 프로필에서 공증 앱 빌드 10의 실제 네이티브 호스트와 연결해 통과했다. [브라우저 검증](browser-matrix.md#firefox-설치-시-데이터-고지) · [Mozilla 소스 제출 안내](https://extensionworkshop.com/documentation/publish/source-code-submission/)

커밋 `b495988`은 비공개 창에서 로그인 저장과 새 패스키 등록을 막는다. 창별 승인 후 채우기와 기존 패스키 로그인은 제공한다. 확장 단위 시험 17건, Chromium 팝업 시험 2건, 배포 검증 포함 Python 시험 102건이 통과했다. Firefox 162.0.2 일반 창에서 공증 빌드 10 호스트와 연결했다. 새 Firefox 소스 ZIP을 풀어 오프라인으로 빌드한 Chrome·Firefox 확장의 7개 파일씩이 제출 ZIP과 일치했다. 두 제출 ZIP의 고지와 세 ZIP의 해시도 대조했다. [비공개 창 시험](browser-matrix.md#비공개-창) · [확장 후보 CI](https://github.com/jinzer0/vaulta/actions/runs/53010378833)

커밋 `5bf2c35`는 패스키 요청을 네이티브 호스트에 보내기 직전에 활성 탭과 권한을 다시 확인한다. 준비 응답을 기다리는 동안 탭을 바꿨을 때의 미전송을 회귀 시험으로 확인했다. 단위 시험 18건, Playwright 40건, 실제 Chromium과 VaultService 통합 시험 7건이 통과했다. Firefox 전용 실행에서 Chromium 전용 8건을 건너뛰었다. Firefox 162.0.2 일반 창과 공증 빌드 10 호스트의 연결도 통과했다. 이 커밋의 소스 ZIP을 다시 빌드해 Chrome·Firefox 제출 ZIP의 7개 파일씩을 대조했다. [확장 후보 CI](https://github.com/jinzer0/vaulta/actions/runs/53010642962) · [브라우저 검증](browser-matrix.md)

별도 검토에서 공증 빌드 10 ZIP의 고지 리소스를 대조했다. 저장소 Apache-2.0 원문, 참조와 바이트가 일치하는 제품 고지 292개, EFF 고지, Rust 라이브러리 고지를 확인했다. Chrome·Firefox 제출용 ZIP은 보관한 해시와 일치했고, 각각의 7개 파일이 대응하는 로컬 빌드 출력과 일치했다. 두 확장의 고지는 저장소 생성기로 다시 생성한 결과와 일치했다. [배포 ZIP 자동 검사](release.md#무료-기능과-고지)로 세 ZIP을 다시 확인했다. 실제 스토어 서명본, 제출본별 소스 커밋 증명과 최종 재배포 검토는 남아 있다.

커밋 `5bf2c35`의 개발용 확장을 설치된 Firefox 162.0.2의 일회용 프로필에서 시험했다. Firefox 추가 기능 관리자의 비공개 창 권한을 정상 UI에서 허용했다. 실제 비공개 창 두 곳의 독립 승인, 합성 채우기, 로그인 저장·패스키 등록 조작 제한, 창 닫기와 연결 해제를 통과했고 임시 프로필을 삭제했다. [비공개 창 검증 범위](browser-matrix.md#비공개-창)

공증 빌드 10 및 커밋 `5bf2c35`의 Chrome·Firefox 제출 ZIP 고지를 다시 대조했다. RE2JS 2.13.1의 npm 무결성 값, 설치 파일, Firefox 소스 ZIP 잠금 파일이 일치했고 npm의 소스 커밋과 상위 태그도 같았다. UniFFI 0.31.2의 로컬 크레이트 8개와 public-suffix 0.2.0의 소스 커밋은 공증 빌드의 고지에서 안내하는 커밋과 일치했다. 로그인 없이 두 Vaulta 커밋의 라이선스 원문과 확장 잠금 파일, 고지에서 안내하는 UniFFI 라이선스 원문을 받아 로컬 파일과 바이트 단위로 대조했다. [앱 라이선스](https://github.com/jinzer0/vaulta/blob/79485d812caabd532b73692f5db49c7ebd1d4450/LICENSE) · [확장 잠금 파일](https://github.com/jinzer0/vaulta/blob/5bf2c35e65848efcc6e459f2f55bd8949eb59d32/apps/extension/package-lock.json) · [의존성 소스 기록](../packaging/licenses/README.md)

현재 로컬 후보와 제출용 ZIP을 아래 해시로 식별한다. 앱 빌드 10은 서명 전 패키징으로 `CFBundleVersion`에 `10`을 사용했다. 원본 `79485d8`의 plist 값은 `2`이며, 대조한 plist에서 달라진 필드는 이 값 하나였다.

| ZIP | 소스 | SHA-256 |
| --- | --- | --- |
| macOS 공증 빌드 10 | `79485d8` | `7a43862da3d332b0a60f3f0162c54b9ac29e0d52e9d570f807f1523c1658b4b0` |
| Chrome 제출용 | `5bf2c35` | `8a6d5ebcc0827bcfc24d13b15c3cb708ea013df753dcec70945ffc885d034aa5` |
| Firefox 제출용 | `5bf2c35` | `1adac6250613dca50afc62fb601c0453c9ff35e4922b57ead2a221525f70bf59` |
| Firefox 소스 | `5bf2c35` | `44c694f29d6f4de9b0038893202acca165d27e85f9d38273b411290ee64b8f3f` |

이전 `m1-notices` 후보에 반영한 RE2JS 2.13.1이 포함한 Unicode 17.0.0 데이터 및 Go `regexp`, Google RE2, Google RE2/J의 고지와 라이선스 원문을 Chrome·Firefox 제출용 ZIP에 포함했다. 두 ZIP의 일곱 파일을 이전 제출본과 비교해 `Third-Party-Notices.txt`만 바뀐 것을 확인했다. 재추출한 고지는 생성 결과와 바이트 단위로 일치했다. Chrome ZIP의 SHA-256은 `3d14b088095bd004831bac965152c5790eeb54e151767e00b51d49594162e7b3`, Firefox ZIP은 `077cbe60623e679955deee98d3e9bc53e12a162bb00cc270c4baef87764899cd`다. 배포 후보 앱의 고지는 공증 빌드 7의 추출본과 다시 대조했다. [고지 원문과 출처](../packaging/licenses/README.md)

라이선스 및 확장 빌드 시험 12개, 확장 단위 시험 10개, Playwright 46개가 통과했다. Firefox에서 Chromium 전용 8개를 건너뛰었다. 설치된 Firefox에서 네이티브 호스트와 `VaultService`도 연결했다. 브라우저 시험은 바이트가 동일한 이전 실행 파일에 대한 결과다. 스토어 서명과 최종 배포본 검증은 남아 있다. [브라우저 시험](browser-matrix.md)

빌드한 개발용 macOS 앱과 Chrome·Firefox 확장, 외부 도구를 포함한 KDBX 비교표로 Python 검증 85개 전체가 통과했다. 이 실행에서 배포물 고지와 런타임 의존성, 등록·해제, 다른 팀과 변조 거부 검사를 포함했다. 공증 빌드 1·2 키트의 파일과 해시는 이 Mac의 Command Line Tools에서 확인했으며 `python3`과 `stapler`를 찾았다. [시험 결과와 한계](device-checks.md)

## 공증 앱 승인창과 빌드 1·2 키트 재검증

- 공증 빌드 10의 실제 AppKit 승인창에서 Firefox 페어링, 채우기 거부와 승인, 생성·저장 거부와 승인, 잠금과 재페어링을 시험했다. 같은 합성 금고를 다시 열어 가입 때 저장한 값이 채워졌다. 앱과 서명된 번들 호스트의 IP 송신을 차단한 실행도 통과했다. 전체 기기의 오프라인 검증은 별도로 남아 있다. [브라우저 검증 범위](browser-matrix.md#공증-앱의-실제-승인창)
- 정식 Chrome에서 툴바 팝업의 페어링, 채우기 거부와 승인, 같은 이름으로 표시된 합성 계정 선택을 공증 빌드 10으로 확인했다. [시험 범위](browser-matrix.md#공증-앱의-실제-승인창)
- `38638fa` 스크립트를 넣은 공증 빌드 1·2 키트의 재추출과 해시 검사를 통과했다. 시험 프로세스의 IP 송신을 차단한 상태에서 실제 교체·실패 후 원복을 다시 확인했다. [키트와 검증 결과](updates.md#신뢰하는-zip-두-개로-오프라인-업데이트)

## 저장 재시도와 첨부 저장창 회귀 시험

- 백업 디렉터리와 스냅샷 항목의 동기화 실패를 각각 반복 주입했다. 실패할 때마다 원본을 보존하고 성공한 재시도에서 복구 사본 하나를 유지했다. 관리 스냅샷을 직접 열면 편집이 거부되고 별도 파일로 내보낸 금고는 편집할 수 있었다. Rust 워크스페이스 시험과 실제 APFS 볼륨의 용량 부족·재시도·복원 시험을 통과했다.
- Swift 시험 56개가 통과했다. 첨부 회귀 시험에서는 승인 취소, 금고 잠금, 상세·편집 변경과 저장 중 상세가 바뀌었을 때 평문 파일이 생성되지 않는 동작을 확인했다. 이 Mac의 최적화 개발 후보에서 파일명이 보이는 실제 AppKit 저장창을 열고 합성 금고의 CLI 잠금 요청을 승인했다. 잠금 상태로 전환되면서 저장창이 닫혔고 내보낼 파일은 생성되지 않았다. 금고의 해시도 유지됐다. 새 공증 후보에서 재시험한다.
- macOS에서 CLI 표준 출력을 `/dev/null`로 보내면 `poll`이 쓰기 준비 상태를 반환하지 않아 잠금 후에도 종료 코드 7이 발생했다. `select`로 출력을 기다리도록 수정했다. CLI 회귀 시험과 잠금 중 스트리밍 중단 시험이 통과했다. 앱 번들에 반영한 뒤 같은 리디렉션으로 잠금 성공, 저장창 닫힘 및 금고 파일 보존을 다시 확인했다.

## 브라우저 승인 취소 회귀 시험

- 합성 금고의 저장 승인을 보류한 상태에서 네이티브 호스트 프로세스의 표준 입력을 닫았다. 호스트가 응답 없이 종료됐고 대기 승인이 해제됐다. 기존 승인 ID를 다시 누른 뒤에도 금고 파일이 그대로였으며 이어진 새 요청은 정상 승인됐다. Rust 워크스페이스 시험 123개가 통과했다. [네이티브 호스트 시험](../crates/native-host/tests/browser.rs)
- 확장 단위 시험 21개에서 같은 탭 새로고침과 Basic Auth 요청 중단을 시험했다. Firefox의 패스키 프레임 시험 4개가 통과했고 Chromium 전용 기능 정책 시험 1개를 건너뛰었다. 시험용 Chromium 시작 오류로 이 Mac의 전체 Playwright 재실행은 남아 있다. [확장 시험](../apps/extension/tests)
- 최적화 후보의 링크 기록을 조사해 Swift 빌드가 Debug용 Rust 아카이브를 선택한 것을 확인했다. 패키징에서 프로필별 아카이브를 절대 경로로 지정하고 링크 맵을 검사하도록 수정했다. 두 프로필의 앱 조립을 통과했고 후보 앱의 IPC 심볼을 Release 아카이브와 대조했다. Firefox 162.0.2의 팝업 탭을 승인 대기 중 닫자 실제 번들 호스트가 끝나고 AppKit 승인창이 화면에서 사라졌다. 합성 입력란과 금고 파일도 그대로였다. 팝업을 새로 열어 계정 조회와 채우기를 승인하자 합성 값이 채워졌다. 정식 툴바 팝업에서 직접 승인하는 시험과 새 공증 후보의 재시험은 남아 있다. [통합 CI](https://github.com/jinzer0/vaulta/actions/runs/53016977989)

## 공증 빌드 11과 확장 제출 ZIP

- Vaulta `0.1.0 (11)`은 소스 `bec632926137bf9f246b98fe924bfa27ef943d9f`의 최적화 빌드다. 패키징에서 `CFBundleVersion`을 `11`로 지정했다. Apple 공증 결과는 `Accepted`, 지적 사항은 0건이었다. 티켓을 붙인 ZIP을 새 폴더에 풀어 앱과 두 도구의 arm64, Hardened Runtime, 서명 타임스탬프와 CDHash를 확인했다. CDHash는 Apple 기록과 일치했고 검역 속성을 붙인 앱은 Gatekeeper와 배포 평가를 통과했다. 본체·호스트 변조와 다른 팀 ID는 거부됐다. ZIP SHA-256은 `ec9edfd5a2e5f0e7f41ef4dfdf084175b660a582de093dad17e1df4e802b7337`이다.
- 공증 ZIP의 재추출본으로 10→11 교체와 교체 직후 검증 실패 시 빌드 10 원복을 확인했다. 연결된 표준 경로와 시험 프로세스의 IP 송신을 차단한 고정 ZIP 경로가 모두 통과했다. `Vaulta-M1-build10-11-offline-pinned-kit-91c4d14.zip`은 재포장 결과가 바이트 단위로 일치했고 재추출 후 `--check-kit --pair 10-11`을 통과했다. 키트 SHA-256은 `b0f388e433c9a3f501545ee5d8c3814673025ae5aad18316f2a306053d23da2e`다. [업데이트 검증 범위](updates.md#공증-빌드-10에서-11로-업데이트)
- 설치된 Firefox 162.0.2의 일회용 프로필에서 공증 빌드 11과 번들 호스트를 사용했다. 확장 팝업 탭을 닫자 화면의 AppKit 승인창이 사라졌고 입력란과 금고가 그대로였다. 새 팝업에서 계정 조회와 채우기를 승인해 재사용을 확인했다. 별도 실행에서 공증 CLI에 `/dev/null`로 표준 출력을 보내면서 합성 금고 잠금을 승인했다. 실제 첨부 저장창이 닫혔고 금고 해시와 내보내기 전 상태가 유지됐다.
- 정식 Chrome 159.0.8154.113의 실제 툴바 팝업을 공증 빌드 11의 네이티브 호스트와 Release 라이브러리를 사용한 Swift 시험 서비스에 연결했다. 채우기, 생성·저장, 변경 후 재열기와 잠금 시 채우기 거부를 통과했다. 시험 서비스가 승인 응답을 처리했다.
- 이어서 정식 Chrome의 실제 툴바 팝업과 공증 빌드 11의 AppKit 승인창을 함께 시험했다. 승인창의 요청 프로세스를 번들 호스트와 대조하고 보이는 버튼을 클릭했다. 팝업을 닫아 대기 요청을 취소한 뒤 새 요청을 승인해 채우기를 확인했다. 새 일회용 프로필에서 첫 채우기를 거부하자 입력란이 비어 있었고, 다른 합성 계정을 선택해 승인하자 그 계정의 값이 입력됐다. 두 실행 모두 금고 해시가 유지됐다. [브라우저 시험](browser-matrix.md#공증-앱의-실제-승인창)
- 정식 Chrome의 툴바 팝업에서 공증 빌드 11과 번들 호스트로 신규 로그인 저장과 비밀번호 변경을 시험했다. 신규 저장 승인 대기 중 팝업을 닫자 호스트가 종료되고 승인창이 사라졌으며 금고 해시가 유지됐다. 신규 저장과 기존 로그인 변경을 각각 거부한 뒤 다시 승인하자 승인한 경우에만 금고가 바뀌었다. 각각 같은 금고를 잠갔다가 다시 열고 브라우저에서 가입과 변경에 생성한 값을 그대로 채우는지 대조했다. 보조 브라우저 대조 단계는 중단됐다. 별도의 Release 서비스가 변경 전후 금고를 열어 신규 로그인 한 건과 기존 두 항목의 ID·제목·값 보존을 확인했다. 팝업 종료 시 지연 응답과 기록을 막는 회귀 시험을 추가했다.
- 커밋 `7698610`의 Firefox 소스 ZIP을 다시 풀고 npm 잠금 파일과 캐시로 오프라인 빌드했다. Chrome과 Firefox 제출 ZIP 각각의 7개 파일이 작업 트리에서 따로 빌드한 결과와 일치했고, 고지도 검사했다.
- 같은 소스 ZIP에서 모듈 목록을 기록하는 빌드와 소스맵을 수집하는 빌드를 별도로 재현했다. 두 실행 모두 Chrome·Firefox 제출 ZIP의 각 7개 파일과 바이트 단위로 일치했다. 번들에 들어간 `tldts`의 Public Suffix List와 RE2JS의 Unicode 17.0.0 데이터는 최종 JavaScript의 값과 대조했다. 제출용 산출물의 해시, 제3자 고지와 모듈 목록을 함께 검토할 수 있다. [브라우저 설치 검증 범위](browser-matrix.md#공증-앱의-실제-승인창)
- 브라우저 제출 ZIP과 소스 ZIP의 SHA-256을 `dist/release/extensions/m1-store-7698610/SHA256SUMS.txt`에 기록했다. Python 기본 시험 104개와 산출물 검사 4개가 통과했다. 기본 실행에서 선택 시험 6개를 건너뛰었다. 공증 빌드 11의 APFS GUI 시험은 XCTest Runner가 macOS 자동화 모드를 켜는 중 시간 초과로 멈췄다. 시험 본문은 시작되지 않았고 시험 볼륨은 분리됐다.

- 같은 공증 빌드 11을 macOS 손쉬운 사용 API로 직접 조작해 별도로 재시험했다. 전용 128 MiB APFS 이미지에서 실제 `ENOSPC`를 확인했다. 저장 실패 후 암호화 파일의 바이트와 inode, 편집 초안이 유지됐다. 공간을 확보해 같은 초안을 다시 저장한 뒤 암호화 파일이 바뀌고 기존 바이트가 백업에 남는지 확인했다. 금고를 잠갔다가 다시 열어 빠른 검색에서 찾은 항목의 제목을 편집창에서 대조했다. 시험 볼륨을 분리하고 앱 서명을 다시 검사했다.

- 공증 빌드 11에서 시험 프로세스의 IP 송신을 차단한 채 금고 두 개를 열었다. 한 금고에서 쓰기 권한을 막아 저장 오류와 초안 보존을 확인했다. 권한 복원 후 앱에서 이전 스냅샷을 골라 복원했으며 복원된 금고는 선택한 암호화 백업과 바이트 단위로 같았다. 계속 열어 둔 다른 금고의 해시는 그대로였다. 앱을 재시작해 두 금고를 다시 열고 각각의 합성 항목 제목과 공개한 값을 대조했다. 앱 서명을 다시 검사했다.
- 같은 공증 빌드 11의 실제 첨부 화면에서 TXT 원문, PDF의 1→2→1 페이지 이동, 지원하지 않는 파일의 오류 문구를 확인했다. TXT 미리보기 도중 번들 CLI의 잠금 요청을 승인하자 미리보기와 원문이 사라졌다. 앱 프로세스의 IP 송신과 IPC에 지정한 세 경로 이외의 파일 쓰기를 제한했다. 시험 홈·임시 폴더·앱 표준 로그에 합성 표식이 없었고 금고 해시와 앱 서명이 유지됐다. 시스템 섬네일·Spotlight·충돌 보고서 검사는 남아 있다.
- 공증 빌드 11의 실제 첨부 내보내기 경고에서 취소하자 파일이 생성되지 않았다. 다시 승인하고 저장창에서 전용 출력 폴더를 선택했다. 해당 경로에만 원본과 같은 바이트가 권한 `0600`으로 생성됐고 금고 해시와 앱 서명이 유지됐다. 시험 앱의 IP 송신 및 쓰기 경로를 제한했다.
- 공증 빌드 11의 CLI와 격리된 Release 서비스를 연결해 실제 가상 터미널에서 생성·선택 조회·잠금, 빈 암호와 틀린 암호, Ctrl+C·D 및 SIGINT·SIGTERM·SIGHUP 뒤 암호 표시 차단과 터미널 속성 복구를 확인했다. 잠금 중 대기한 조회에 재인증 후 예전 승인을 적용해도 종료 코드 4와 빈 표준 출력이 유지됐고, 새 승인은 정상 처리됐다. 총 18개 판정이 통과했다.
- Chrome·Firefox 제출 ZIP의 번들에 합성 브라우저 API와 DOM을 연결한 시험 10개가 통과했다. 한 칸·여섯 칸 OTP의 첫 0 보존, 만료 시 미입력, 같은 출처에서 계정 선택 유지, 출처 전환 중 대기 중인 입력 취소를 확인했다. 정식 Chrome의 별도 헤드리스 프로필로 실행한 폼 시험 3개도 통과했다. 실제 브라우저와 공증 앱을 연결한 실시간 OTP 경계 시험은 남아 있다.
- 같은 공증 앱의 실제 AppKit 승인창과 번들 CLI를 연결했다. 가상 터미널에서 생성과 재인증을 승인하고 입력 숨김과 터미널 속성 복구를 확인했다. 선택 필드 조회를 승인 대기 중에 두고 앱 메뉴의 전체 잠금을 실행하자 표준 출력 없이 취소됐다. 재인증 뒤 이전 금고 핸들은 거부됐고, 새로운 승인은 명시적으로 선택한 사용자명만 반환했다.
- Firefox 162.0.2의 일회용 프로필에서 공증 빌드 11의 번들 호스트와 실제 탐색 툴바를 연결했다. 확인한 툴바 버튼을 손쉬운 사용 동작으로 눌렀고 Gecko가 두 시험 조건 모두의 뷰를 `POPUP`으로 보고했다. 자동 닫힘 기본값에서는 페어링 승인 대기 중 호스트가 종료되고 승인창이 사라지는 현상이 재현됐다. 일회용 진단 프로필에서만 자동 닫힘을 끄면 팝업을 직접 닫았을 때 대기 중 채우기 취소, 실제 승인창의 거부, 새 요청 승인과 합성 값 채우기가 모두 통과했다. 취소·거부 시 입력란은 비었고 모든 흐름에서 금고 해시는 유지됐다. 기본값의 페어링 승인은 수정 후 재검증이 필요하다.
- 커밋 `d82d2b8`과 후속 `b978559`의 GitHub Actions 일반 macOS와 UI 작업이 모두 통과했다. 후속 일반 작업은 최적화 앱 번들과 배포 제어 시험 111개를 검사했다. UI 로그에서 라이트·다크·실패 후 복구 XCUI 시험 3개가 모두 통과했다. [후속 CI](https://github.com/jinzer0/vaulta/actions/runs/53018462911) · [일반 macOS 작업](https://github.com/jinzer0/vaulta/actions/runs/53018462911/job/164165422855)

## 공증 빌드 12와 Firefox 기본 설정

- 빌드 11의 승인창은 `makeKeyAndOrderFront`로 키 윈도우를 요청했다. Firefox의 기본 팝업은 페어링 중 닫혀 호스트와 승인창도 사라졌다. 수정본은 클릭한 컨트롤에 키 입력이 필요할 때만 키 윈도우가 되도록 하고 `orderFrontRegardless`로 승인창을 표시한다. 기존 코드에서 키 요청과 표시 정책에 대한 두 단정이 실패했고, 수정 뒤 회귀 시험을 포함한 Swift 시험 57개가 통과했다. [AppKit 패널의 키 입력](https://developer.apple.com/documentation/appkit/nspanel/becomeskeyonlyifneeded) · [포커스 유지 순서 변경](https://developer.apple.com/documentation/appkit/nswindow/orderfrontregardless%28%29)
- 시험용 수정 앱과 공증 빌드 12를 Firefox 162.0.2의 별도 일회용 프로필에서 시험했다. 자동 닫힘 기본값에서 Gecko가 보고한 실제 툴바 팝업 두 개를 대조했다. 페어링을 승인할 때 연결이 유지됐고, 팝업을 닫으면 대기 중인 채우기와 호스트가 종료됐다. 앱 승인창에서 거부하면 입력란이 비었고 새 요청을 승인하면 선택한 합성 값만 채워졌다. 금고 해시는 그대로였다. 개발용 확장 시험이며 스토어 서명본 설치는 남아 있다. [브라우저 시험](browser-matrix.md#공증-앱의-실제-승인창)
- 후속 시험은 Firefox 팝업 자동 닫힘 설정을 지정하지 않은 새 프로필에서 공증 빌드 12와 최신 제출 ZIP의 개발용 사본을 연결했다. 실제 툴바 팝업 네 개에서 페어링 취소·거부·승인과 채우기 취소·거부·승인을 확인했다. 페어링 대기 중 팝업이 유지됐고, 팝업을 닫으면 승인창과 호스트가 종료됐다. 거부 후 연결이 끊긴 상태에서 새 페어링 승인이 가능했다. 거부와 취소 후 빈 입력란과 금고 해시를 대조했다.
- 후속 Swift 시험은 두 표시 메서드를 구분한다. 시험용 소스에서 `orderFront(nil)`을 쓰자 두 단정이 실패했고, 기존 수정의 `orderFrontRegardless()`를 쓰자 전체 Swift 시험 57개가 통과했다.
- 소스 `372f0634ce6d0261182962bae4ebf48e88fadf43`에서 최적화 후보를 한 번 빌드하고 한 번 공증에 제출했다. Apple은 `Accepted` 및 지적 사항 0건을 반환했다. 티켓 첨부, 배포 ZIP 재추출, 서명과 Apple의 arm64 CDHash 대조, Gatekeeper·배포 평가, 변조와 다른 팀 ID의 거부를 확인했다. ZIP SHA-256은 `df9cd531d4d42cfbb287f37ddbf7986c2c440ba7e8afa97967c38daf25595e4c`다.
- 이 Mac에서 공증 빌드 11→12 실제 교체와 실패 후 11 원복을 표준 경로와 시험 프로세스의 IP 송신 차단 상태에서 모두 통과했다. 인접 합성 금고와 원본이 유지됐다. [업데이트 검증](updates.md#공증-빌드-11에서-12로-업데이트)
- 재추출한 공증 빌드 12의 CLI를 격리된 가상 터미널에서 실행했다. 실제 AppKit 창에서 합성 금고 생성을 승인했고 암호 미표시와 터미널 상태 복구를 확인했다. 조회 승인 대기 중 앱 메뉴에서 전체 잠금을 선택하자 요청이 취소됐고 표준 출력은 비어 있었다. 앱에서 재인증한 뒤 이전 핸들은 거부됐으며 새 승인에서는 선택한 필드만 반환됐다.
- 같은 공증 CLI로 미리 만든 합성 금고를 처음 여는 경로를 대조했다. 처음 몇 차례는 데스크톱 자동화가 승인창을 감지하지 못했다. 배포용 FFI를 연결한 격리 서비스에서 해당 승인을 확인했고, 새로 시작한 공증 앱에서도 기존 Chrome 시험 금고와 SSH 시험 금고를 각각 실제 AppKit 승인으로 여는 데 성공했다.
- 공증 빌드 11·12 고정 ZIP 시험 키트는 두 번 생성한 결과가 일치했다. 재추출 후 파일 6개의 해시와 키트 점검이 통과했다. 빌드 12 ZIP을 바꾸고 목록의 해시까지 갱신하자 내장 해시 대조에서 거부됐다. 키트에서 꺼낸 ZIP과 스크립트로 시험 프로세스의 IP 송신을 막고 교체와 원복을 다시 확인했다. 기기 전체의 첫 오프라인 실행은 아직 남아 있다. [시험 키트와 해시](device-checks.md#빌드-1112-시험-키트)
- 정식 Chrome 159.0.8154.113의 일회용 프로필에서 공증 빌드 12와 실제 툴바 팝업을 연결했다. 앱에서 새 합성 금고와 항목을 만든 뒤 페어링·채우기 승인과 거부를 확인했다. 팝업을 닫으면 Chrome의 `POPUP` 컨텍스트와 대기 중인 번들 호스트, AppKit 승인창이 사라졌다. 거부와 취소 후 입력란은 비어 있었고, 승인했을 때 선택한 값만 채워졌다. 금고 해시는 유지됐다. 각각의 검증에 Chrome 제출 ZIP을 푼 개발용 사본을 사용했다. [Chrome 실제 승인창](browser-matrix.md#공증-앱의-실제-승인창)
- 같은 Chrome과 공증 빌드 12의 실제 승인창에서 합성 8초 주기 TOTP를 시험했다. 승인된 네이티브 응답을 브라우저 시험 도구에서 실제 주기 교체까지 지연하자 여섯 칸이 비어 있었고 입력 이벤트도 없었다. 새로 승인한 코드의 여섯 자리와 독립 기준값이 일치했다. 별도 실행에서 OTP 승인 대기 중 실제 팝업을 닫거나 탭을 다른 HTTPS 출처로 이동하자 각각 번들 호스트와 승인창이 종료됐다. 닫기 시 필드와 이벤트 기록이 비어 있었고, 이동 실행은 출처 전환 전후에 빈 필드와 이벤트 0건을 확인했다. 금고 해시는 유지됐다.
- 정식 Chrome, 공증 호스트 및 동일 소스의 격리된 제품 서비스에서 같은 출처의 사용자명 전용 페이지와 비밀번호 전용 페이지를 이동했다. 처음 두 번째였던 선택 계정은 비밀번호 페이지에서 `Continue`와 함께 첫 후보에 표시됐고, 해당 계정의 비밀번호만 입력됐다. 확장 `7698610`으로 실시간 재시험했을 때 입력 뒤 110.3초에 선택과 `Continue`가 유지됐다. 121.2초에는 `Continue`가 사라졌고 계정 두 개와 기존 입력값은 유지됐다.
- 공증 빌드 12의 실제 승인창과 합성 SSH 키로 승인 범위를 시험했다. 한 번 허용한 뒤 같은 연결에서 다시 요청하자 승인창이 열렸다. 5분 허용은 같은 연결에서만 동작했고 별도 `ssh-add -T` 프로세스는 새 승인이 필요했다. 원래 연결은 288초에 서명했고 5분이 지난 뒤 새 승인창이 열렸다. 앱의 전체 잠금 중 서명은 거부됐고, 재인증 뒤에도 새 승인을 선택한 OpenSSH 서명 검사만 통과했다. 별도로 키·인증서·루프백 Git을 포함한 SSH 에이전트 시험 8개가 통과했다.
- 공증 빌드 12에서 앱 프로세스의 IP 송신을 막고 합성 금고 두 개의 백업 복원을 재시험했다. 한 금고의 쓰기 권한을 막자 초안과 두 금고의 암호화 파일이 유지됐다. 앱에서 이전 백업을 골라 복원한 금고는 백업과 바이트 단위로 일치했고, 열어 둔 다른 금고의 해시는 유지됐다. 앱을 재시작한 뒤 두 금고의 항목과 합성 값을 다시 확인했다.
- 공증 빌드 12를 실제 128 MiB APFS 시험 이미지에서 열었다. `ENOSPC`로 저장에 실패했을 때 초안과 암호화 원본의 바이트·inode가 유지됐다. 이미지에서 공간을 확보한 뒤 초안을 저장했고, 원본 바이트가 백업에 남았다. 금고를 잠갔다 다시 열어 저장한 항목을 확인하고 시험 이미지를 분리해 제거했다.
- 빌드 12 수정이 들어간 커밋 `32b0e87`의 원격 macOS 및 macOS UI 작업이 모두 통과했다. 일반 작업은 포커스 회귀 시험을 포함한 Swift 시험 57개, 배포 점검 112개, Playwright 시험 43개와 실제 제품 서비스 연동 시험 7개의 통과를 기록했다. 일반 Playwright 실행에서 환경 조건이 다른 시험 9개를 건너뛰었다. UI 작업의 `testDarkWorkspace`, `testLightWorkspace`, `testFailedSaveAndBackupRecovery`도 모두 통과했다. [일반 macOS 작업](https://github.com/jinzer0/vaulta/actions/runs/53025408986/job/164188582305) · [macOS UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53025408986/job/164188582066)

## 공증 빌드 12와 확장 제출본의 재배포 고지

네 ZIP의 내부 무결성과 보관한 해시를 대조했다. 같은 소스와 의존성으로 다시 만든 고지가 앱과 두 확장 제출본에 들어 있는 고지와 바이트 단위로 일치했다. 앱에 포함된 Rust 1.101.0 표준 라이브러리 고지와 EFF 단어 목록 고지도 확인했다. Firefox 소스 ZIP의 저장소 파일 49개는 모두 해당 커밋과 일치했고, 추가 파일은 전체 커밋을 기록한 `source.sha` 한 개다. [ZIP 고지 검사](release.md#무료-기능과-고지)

| ZIP | 소스 | SHA-256 |
| --- | --- | --- |
| macOS 공증 빌드 12 | `372f063` | `df9cd531d4d42cfbb287f37ddbf7986c2c440ba7e8afa97967c38daf25595e4c` |
| Chrome 제출용 | `7698610` | `e0cbe503e88955369f8c47075eef76306b49ed6896a5fb1cba41551f5a3a4948` |
| Firefox 제출용 | `7698610` | `61f30d4b1587022a04a1d580dc6a4396a28077aaad0238fb13e4c83c485f345c` |
| Firefox 소스 | `7698610` | `2394b6edf034c4a59736072e3916638fc9ae7867dfaf39883a8e9f6a3b0440ab` |

- 앱의 MPL 대상 UniFFI 0.31.2와 Public Suffix List를 고지의 소스 커밋에 연결했다. UniFFI 크레이트 8개와 `public-suffix` 0.2.0 크레이트의 체크섬은 앱의 `Cargo.lock`과 일치했다. 로그인 없이 받은 UniFFI 라이선스 원문과 Rust용 목록·생성 테이블은 로컬 사본과 일치했다. 앱 실행 파일에서 생성 테이블과 UniFFI 런타임·브리지 심볼을 확인했다. [UniFFI 소스](https://github.com/mozilla/uniffi-rs/tree/05b45b110f652d58d94c653992aeb3adc3a094f4) · [Rust용 목록](https://github.com/1Password/passkey-rs/blob/d619c62515ed34a62152393e2d341023726b4433/public-suffix/public_suffix_list.dat)
- 확장 번들에는 `tldts`의 Public Suffix List 트라이와 RE2JS의 Unicode 17.0.0 표가 들어 있다. 로그인 없이 소스 링크와 생성기를 확인했다. npm에서 다시 받은 `tldts` 7.6.10과 RE2JS 2.13.1의 무결성 값은 Firefox 소스 ZIP의 잠금 파일과 일치했다. `tldts` 트라이는 고정한 소스 블롭과 같았다. RE2JS 원본 포트의 세부 리비전은 미확정이다. [확장용 목록](https://github.com/publicsuffix/list/blob/12c041cdee5e0c1f58bbb79e9b5bb8866d556023/public_suffix_list.dat) · [RE2JS 생성기](https://github.com/le0pard/re2js/blob/f373c49b5f13bc93a786b0f1b2290a18848cf762/tools/scripts/genUnicodeTable.js) · [소스 근거](../packaging/licenses/README.md)
- 빌드 12에 대응하는 로컬 소스 ZIP `Vaulta-0.1.0-build12-source.zip`에 저장소 파일 236개와 UniFFI 생성 파일 3개를 담았다. 저장소 파일의 바이트와 권한을 커밋과 대조했다. 빌드 12에 사용한 로컬 라이브러리로 바인딩을 다시 생성해 Swift 파일·C 헤더·모듈 맵의 바이트를 대조했고, 소스 ZIP을 다시 풀어 생성 파일 해시를 검증했다. 소스 ZIP의 SHA-256은 `fa2e2422561b3bd4c2a240b39b0f4ccd993f8b966ee8e811e5886138f8de579f`다. 배포 채널에서 수신자가 소스를 받을 수 있는지 확인하는 일과 최종 재배포 검토는 남아 있다.

## 분할 OTP 수정과 확장 제출본

확장 커밋 `970ff15`는 OTP 입력 묶음이 완료되기 전에 만료되거나 값 대조에 실패하면 기존 값을 복원한다. 복원된 경우 입력·변경·제출 이벤트가 발생하지 않는다. 계속 실행되는 입력 이벤트 처리 중 코드가 만료되면 이미 확정한 입력을 유지하고 자동 제출을 건너뛴다.

- Chromium·Firefox에 추가한 회귀 시험 여섯 개는 수정 전 각각 실패했다. 수정 후 두 브라우저의 폼 시험 32개, 확장 단위 시험 22개, 전체 Playwright 시험 49개가 통과했다. 환경 조건이 다른 Playwright 시험 9개를 건너뛰었다. 별도로 두 브라우저에서 유효한 OTP를 한 칸·여섯 칸에 넣었을 때 선택한 자동 제출이 한 번씩 실행되는 것을 확인했다.
- ZIP을 재추출한 소스에 잠금 파일과 일치하는 의존성을 설치해 Chrome과 Firefox 확장을 각 한 번 빌드했다. 새 제출 ZIP의 7개 파일은 해당 출력과 일치했고, 이전 제출본과 비교해 `background.js`가 바뀌었다. 두 ZIP의 라이선스와 고지를 대조했다. Firefox 소스 ZIP의 저장소 파일 49개는 모두 커밋 `970ff15`와 일치했다.
- 새 Chrome 제출 ZIP을 푼 개발용 확장과 공증 빌드 12의 실제 승인창에서 OTP 만료 후 미입력과 새 코드의 여섯 칸 입력을 재검증했다. 같은 배치의 Firefox 제출 ZIP도 Firefox 162.0.2의 기본 자동 닫힘 설정에서 실제 툴바의 페어링·채우기 승인과 거부·닫기 취소를 통과했다. 스토어 서명본 시험이 남아 있다.
- 새 Chrome 제출 ZIP과 공증 빌드 12의 서명된 호스트를 격리된 Release VaultService에 연결한 자동 시험 7개가 통과했다. 시험용 Swift 서비스가 승인하며 실제 AppKit 승인창의 결과는 위의 별도 시험에 기록했다.
- 커밋 `a44f81c`의 GitHub Actions 일반 macOS와 macOS UI 작업이 모두 통과했다. 일반 작업에서 Swift 57개, 배포 점검 112개, Playwright 49개와 제품 서비스 연동 7개가 통과했다. 환경 조건이 다른 Playwright 시험 9개를 건너뛰었다. UI 작업의 `testDarkWorkspace`, `testLightWorkspace`, `testFailedSaveAndBackupRecovery`가 모두 통과했다. [일반 macOS 작업](https://github.com/jinzer0/vaulta/actions/runs/53029363657/job/164201720459) · [macOS UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53029363657/job/164201720921)

| ZIP | SHA-256 |
| --- | --- |
| Chrome 제출용 | `605ff34de12ff8d0df6d1a8f70ac2a22abffd133a32b6ad028d44d64d3b46f37` |
| Firefox 제출용 | `a789d1a3d3874f5c5d1aae9c9e2e89085f40553e9841d5f362a77af2211b5c02` |
| Firefox 소스 | `7b5129bd29fc02618c82e429fe5dcae8a557a7ef6d178c21aef1a0a94f70f06a` |

## 공증 빌드 12의 배포 등록과 CLI 첨부 복원

- 앱 ZIP과 대응하는 소스 ZIP을 새 디렉터리에 풀고 두 ZIP의 해시와 무결성을 확인했다. 재추출한 앱의 Developer ID 서명과 공증 티켓, Gatekeeper 평가가 통과했다. 앱과 두 번들 도구는 모두 arm64이며 Mach-O의 배포 대상은 macOS 14.0이었다. 실행 시험 환경은 macOS 27.0이었다.
- 소스 ZIP의 등록 스크립트와 공증 앱의 호스트를 새 시험 홈에 연결했다. Firefox·Chromium·Edge·Vivaldi·Chrome에서 등록과 상태 확인, 같은 등록의 재실행, 내용이 다른 등록 파일의 보존, 제거를 확인했다. Brave의 Chrome 공유 경로도 양쪽 소유권으로 시험했고 시험용 등록은 모두 제거했다. [서명된 배포본 등록 절차](release.md#연결과-제거)
- 별도 시험 홈에서 배포 소스 ZIP의 Chrome·Firefox 등록을 여섯 번 중단했다. 시험 도구가 등록 파일의 원자적 게시 직전·직후 또는 기존 외부 등록을 확인하는 지점에서 해당 설치 프로세스에만 `SIGKILL`을 보냈다. 게시 전에는 등록 파일이 없었고 게시 후에는 완전한 등록 파일이 남았다. 다시 실행해 상태 확인과 제거를 통과했고, 외부 등록은 내용과 inode가 유지됐다. 게시 경계에서 남은 시험용 임시 파일은 재시도를 막지 않았다. 실제 전원 단절은 별도 검증으로 남는다.
- 같은 소스 ZIP에서 추출한 설치 도구와 공증 빌드 12의 서명 호스트로 Chrome·Firefox 연결 해제를 시험했다. 등록 파일을 삭제하기 직전과 직후에 해당 프로세스만 종료했다. 삭제 전 중단에서는 원래 등록의 내용과 inode가 유지됐고 삭제 후 중단에서는 등록이 없었다. 각 경우에 해제를 두 번 다시 실행해 성공했고 Chrome 등록을 없애면 Brave 공유 상태에도 반영됐다. 시험 홈에 함께 설치한 다른 브라우저의 등록은 내용과 inode가 유지됐다.
- 공증 CLI를 IP 송신을 차단한 Release VaultService에 연결했다. 10 MiB보다 1바이트 큰 입력은 승인 요청 생성 전 종료 코드 2와 빈 표준 출력으로 거부됐다. 암호화 금고와 활성 세션이 유지됐다. 정확히 10 MiB인 합성 첨부는 승인 후 저장했고 읽어낸 바이트가 모두 일치했다.
- 같은 CLI가 내보낸 권한 `0600`의 암호화 파일에서 합성 평문 표식이 검출되지 않았다. 작성한 시험 프로세스를 종료하고 원본 금고와 이전 시험 홈을 제거했다. 별도 홈의 두 번째 네트워크 차단 서비스에서 내보낸 파일을 열고 같은 항목과 첨부의 10 MiB 전부를 대조했다. 앱 승인창과 다른 macOS 사용자 계정에서의 복원은 별도 시험이다.
- 별도 실행에서 공증 CLI로 합성 항목 3개와 첨부 7개를 담은 금고를 만들고, 항목 하나를 휴지통으로 옮긴 뒤 암호화 내보내기를 실행했다. 원본과 시험 홈을 제거했다. 새 홈의 두 번째 IP 차단 서비스에서 CLI로 항목 ID·그룹·휴지통 상태와 첨부 7개의 원문 바이트를 대조했다. 같은 이름과 다른 내용, 여러 항목에서 공유한 내용, 한글 파일명, 빈 파일이 보존됐다. 첨부 이름과 MIME은 서비스에서 대조했다. 독립 복원은 같은 Mac의 서로 다른 시험 홈에서 수행했다.
- 첨부 내용과 저장된 검증 정보가 일치하지 않는 합성 KDBX는 Release 서비스에서 손상으로 판정됐다. 공증 CLI는 종료 코드 6과 빈 표준 출력으로 열기를 거부했다. 활성 금고와 내보낸 파일이 생성되지 않았다. 별도 홈에서 정상 대조 파일을 열어 첨부 원문을 대조한 뒤 권한 `0600`의 암호화 복사본을 내보냈다. 두 입력 파일의 해시·크기·inode·수정 시각은 유지됐다. 실제 앱의 오류 화면은 별도 시험이다.
- Firefox 162.0.2 헤드리스 모드에서 최신 제출 ZIP을 푼 개발용 팝업과 공증 빌드 12의 서명 호스트를 연결했다. 카드·신원·주소별로 대상이 둘이면 요청이 중단됐고 승인 요청이 남지 않았다. 대상이 하나면 시험 서비스가 승인문에 선택 필드만 포함됐음을 확인했고 그 한 칸에만 입력됐다. 금고 해시는 유지됐다. 기존 실행기가 기다리던 BiDi 주소 문구를 감지하지 못해 60초 뒤 시험이 중단됐다. 프로필의 BiDi 주소 파일도 읽도록 수정하고 루프백 주소와 포트 검증을 추가했다. [Firefox 시험 실행기](../tests/browser-matrix/firefox.mjs)

## 공증 빌드 12의 CLI 병합과 복원

- 공증 CLI와 IP 송신을 차단한 Release 서비스에서 같은 ID의 항목을 서로 다르게 편집한 합성 금고 두 개를 병합했다. 종료 코드 6과 빈 표준 출력으로 거부됐고 두 파일의 해시·inode·수정 시각과 백업 목록이 유지됐다.
- 같은 파일을 가져오면 두 항목에 새 ID가 부여됐고 원래 항목과 가져온 첨부 바이트가 유지됐다. 충돌이 없는 금고를 병합하면 해당 항목의 ID가 유지됐다. 분석 결과는 합성 항목 5개, 약한 비밀번호 1개, 중복 비밀번호를 가진 항목 2개였다.
- 가져오기 직전의 관리 백업을 복원해 암호화 파일 바이트, 원래 두 항목의 ID와 첨부 원문을 대조했다. 승인은 시험 서비스가 처리했다.

## 공증 빌드 12의 비밀번호와 키 파일 변경

- 공증 CLI와 IP 송신을 차단한 Release 서비스에서 합성 금고의 비밀번호와 키 파일을 함께 변경했다. 변경을 거부하면 파일과 세션 세대가 유지됐고, 새 승인에서만 둘 다 바뀌었다. 이전 조합, 두 혼합 조합, 새 비밀번호만 입력한 경우는 금고를 열지 못했다. 새 조합으로 열어 항목과 첨부를 대조했다.
- 이전 자격 증명으로 저장한 관리 백업은 새 세션에서 제자리 복원 요청이 거부됐고 원본과 백업 바이트가 유지됐다. 원본 시험 홈을 제거하고 별도 서비스에서 복사한 백업을 새 조합으로 열면 실패했다. 이전 조합으로 읽기 전용으로 열자 항목과 첨부가 일치했다. 승인은 시험 서비스가 처리했다.

## 공증 빌드 12와 KeePassXC의 OTP 왕복

- 공증 CLI에서 합성 TOTP가 있는 항목을 저장하고 암호화 KDBX를 내보냈다. IP 송신을 차단한 정식 KeePassXC 2.8.0 CLI가 직접 열어 서로 다른 두 시간 구간의 코드를 독립 기준값과 대조했다. 내보낸 원본 해시는 유지됐다.
- KeePassXC에서 별도 복사본의 제목을 편집해 저장했다. 공증 CLI로 해당 파일을 새 시험 홈에서 읽기 전용으로 열어 이전 항목 ID와 새 제목을 대조했다. 해당 구간의 OTP가 독립 기준값과 같았고 KeePassXC가 저장한 파일의 해시는 유지됐다. 공증 CLI 승인에는 격리된 Release 서비스를 사용했다.

## KeePassXC 참조 필드의 편집 사본 검증

- IP 송신을 차단한 KeePassXC 2.8.0 CLI에서 제목과 UUID를 사용하는 두 사용자명 참조가 대상 항목의 편집을 따라가는지 확인했다. KeePassXC가 생성한 합성 KDBX 3.1은 공증 빌드 12 CLI에서 읽기 전용으로 열렸으며 편집 사본 대상에서 제외됐다.
- KeePassXC가 저장한 합성 KDBX 4.0은 공증 CLI에서 읽기 전용으로 열렸다. CLI는 참조 문자열을 그대로 반환했고 원본 수정은 거부했다. Release 서비스에서 만든 편집 사본을 공증 CLI로 열어 메모와 참조 대상의 사용자명을 변경했다. 항목 ID 3개와 참조 문자열 두 개가 유지됐다.
- KeePassXC에서 편집 사본을 열자 두 참조가 Vaulta에서 변경한 값을 가리켰다. KeePassXC에서 사본의 대상 항목을 다시 바꿔 두 참조가 새 값을 가리키는지 확인했다. 원본 파일은 이전 값과 해시·inode·수정 시각을 유지했다. 참조 해석은 KeePassXC에서 검증했다.

## 공증 빌드 12 호스트의 HTTP Basic 인증

- 정식 Chrome 159.0.8154.113의 별도 헤드리스 프로필에 최신 Chrome 제출 ZIP을 푼 확장을 설치했다. 실제 루프백 HTTPS 서버가 `401` 응답과 Basic 인증 요청을 보냈다. 공증 빌드 12의 서명된 호스트가 Release VaultService에 연결됐고 시험 서비스는 확장 ID, 출처, 선택 항목, 사용자명·비밀번호 범위를 확인했다.
- 승인하면 익명 요청에 이어 인증된 요청 한 건이 성공했다. 같은 출처에 다시 요청하면 Chrome이 앞서 받은 값을 캐시에서 사용했고, 새 Vaulta 승인 요청은 없었다. 다른 포트에 같은 인증 요청을 보내도 브라우저는 값을 전송하지 않았다.
- 거부·팝업의 `Cancel Basic Auth`·25초 제한 경과를 각각 새 프로필에서 시험했다. 서버에는 인증값이 없는 요청만 도착했다. 취소와 만료로 사라진 승인 ID를 다시 승인해도 결과가 전달되지 않았다. 각 실행 후 합성 금고 해시를 대조했다.
- 인증을 준비한 뒤 같은 탭에서 다른 포트로 이동하거나 준비 후 27초가 지난 뒤 처음으로 인증을 요청하는 경우도 각각 확인했다. 두 서버는 인증값이 없는 요청만 받았고 VaultService에 대기 승인 요청이 없었다.
- 시험은 합성 인증서와 루프백 사이트에 필요한 권한을 일회용 프로필에서 미리 설정했다. 실제 브라우저 권한 대화상자와 AppKit 승인창은 실기기 검증에 남아 있다.

## Firefox 기본 포트 수정과 확장 제출본

- 정식 Firefox 162.0.2에서 포트를 명시하지 않은 HTTPS 주소는 실제 Basic 요청의 `challenger.port`를 `-1`로 보고했다. 이전 제출본은 이 요청을 무시했고 Vaulta 승인 요청도 생기지 않았다. 수정 커밋 `51c8ad2`는 같은 HTTPS 출처의 기본 포트에서만 이 값을 허용한다. 명시한 다른 포트, 탭·출처·프레임·서버 비교는 유지한다.
- 수정 전 새 포트 회귀 시험이 실패했다. 수정 후 확장 단위 시험 23개, Playwright 시험 49개와 타입 검사가 통과했다. Playwright 시험 9개는 환경 조건에 따라 건너뛰었다. 새 Firefox 제출 ZIP으로 기본 포트의 `401`에 공증 빌드 12 호스트가 연결됐고, 시험 서비스가 승인한 뒤 인증된 `200` 응답을 한 번 받았다. 별도 비기본 포트에서 Firefox 승인·거부·취소·만료와 캐시·다른 포트 확인을 통과했다. 같은 배치의 Chrome 제출 ZIP도 승인·거부·취소와 캐시 확인을 통과했다. 일회용 프로필은 시험 사이트 권한을 미리 설정했다.
- 수정 커밋의 Firefox 소스 ZIP을 풀어 잠금 파일로 의존성을 설치했다. Chrome·Firefox 제출본을 한 번씩 빌드하고 ZIP 무결성·고지를 검사했다. 런타임은 이전 제출본과 비교해 `background.js`가 달랐다. 소스 ZIP의 저장소 파일 49개와 커밋 기록을 원본 소스와 대조했다.
- `be5870b`의 GitHub Actions 일반 macOS와 UI 작업이 모두 통과했다. 일반 작업에서 승인창 포커스 회귀를 포함한 Swift 57개, 배포 제어 112개, Playwright 49개와 서비스 연동 7개가 통과했다. Playwright 9개는 환경 조건에 따라 건너뛰었다. UI 작업은 다크 모드, 라이트 모드, 저장 실패 후 백업 복구 XCUITest 3개를 모두 통과했다. [일반 macOS](https://github.com/jinzer0/vaulta/actions/runs/53033491476/job/164215442773) · [macOS UI](https://github.com/jinzer0/vaulta/actions/runs/53033491476/job/164215443004)

| 제출본 | SHA-256 |
| --- | --- |
| Chrome 제출용 | `7592cce6c55b30df23021b53589897dbda191e1f428b92960bb0e8372666b88c` |
| Firefox 제출용 | `c2135e784d433549c96a05ad75ff2680a20ed34c9189a6eb2bc3ec7ad0011dbc` |
| Firefox 소스 | `50f5c2250d1a27e70bfd15ab1e9dd7adcfebc7c4f979e17f483e6970fc2bd883` |

## Firefox의 명시적 HTTPS 제출

- 정식 Firefox 162.0.2의 일회용 헤드리스 프로필에서 최신 제출 ZIP의 개발용 사본을 공증 빌드 12 호스트와 연결했다. 기본 채우기에서는 요청이 발생하지 않았다. 팝업에서 제출을 켜고 채우기를 승인하자 같은 출처의 루프백 서버가 합성 값의 HTTPS POST를 한 번 받았다.
- 팝업을 다시 열면 제출 설정이 꺼졌고, GET 폼에서는 제출을 켜도 입력만 채웠다. 승인 대기 중 폼의 제출 주소가 바뀌면 값이 입력되지 않았고 새 요청도 없었다. Firefox를 재시작하고 임시 확장을 다시 설치한 뒤에도 명시적 동의 전에는 제출되지 않았다. 시험 프로필에서 Firefox의 자체 비밀번호 저장을 꺼뒀다.

## Firefox 사이트 권한과 공증 빌드 12의 잠금 처리

- Firefox 162.0.2의 새 헤드리스 프로필에서 `51c8ad2` 제출 ZIP을 푼 팝업과 공증 빌드 12의 서명 호스트를 연결했다. 정확한 HTTPS URL로 제한한 뒤 같은 출처의 다른 경로로 이동하고 팝업을 다시 열자 제안과 저장 조작이 사라졌다. 시험용 카운터에서 추가 금고 검색·폼 검사·쓰기 요청이 없었고 페이지 입력값과 금고 해시가 유지됐다.
- Firefox에서 채우기만 끄거나 저장만 끈 상태를 각각 팝업을 다시 열어 대조했다. 채우기를 끈 상태에서 금고 검색 없이 저장 미리보기와 확인을 거쳐 합성 로그인을 저장했고, 확인 전의 금고 해시는 유지됐다. 저장을 끈 상태에서는 폼 검사 없이 방금 저장한 계정을 찾아 승인 후 채웠고 금고는 유지됐다. 시험 팝업은 비활성 확장 탭에 열었고 일회용 사이트 권한을 사용했다.
- 같은 프로필에서 Firefox 프로세스를 두 번 재시작하고 같은 임시 확장을 다시 설치했다. 저장을 끈 상태와 채우기를 끈 상태가 각각 복원됐다. 새 페어링 뒤 저장을 끈 경우 폼 검사나 쓰기 요청이 없었고, 채우기를 끈 경우 서명 호스트 검색이나 쓰기 요청이 없었다. 금고 해시는 유지됐다.
- 공증 빌드 12의 번들 호스트·CLI와 이 Mac의 OpenSSH를 Release VaultService의 전용 Unix 소켓으로 연결했다. 프로세스의 IPv4와 IPv6 TCP 송신 차단을 확인했다. 페어링한 브라우저 채우기·CLI 조회·SSH 서명 승인이 대기 중일 때 서비스를 잠갔다가 다시 열었다. 이전 요청은 빈 출력 또는 거부로 끝났고 새 페어링이나 새 승인으로만 다시 동작했다.
- 새 Chrome 제출 ZIP과 같은 서명 호스트의 서비스 연동 시험 7개도 통과했다. 시험 서비스에서 승인한 채우기 응답이 브라우저에 도달하기 전에 금고를 잠갔다가 다시 열었을 때 이전 응답은 폐기됐다. 실제 AppKit 승인창을 통한 이 경합은 별도 시험이다.
- 같은 공증 CLI로 2 MiB 합성 첨부가 파이프에 출력되는 동안 격리 서비스에서 잠금·재인증을 세 번 수행했다. 이전 프로세스가 내보낸 합성 데이터는 4–8 KiB였으며 파이프와 당시 진행 중인 청크의 범위로 제한됐다. 세 번 모두 종료 코드 3으로 멈췄고, 새 승인으로 재실행하면 2 MiB 전체가 원본과 일치했다. 금고 해시는 유지됐다. 실제 앱 메뉴로 출력 중 잠그는 시험은 남아 있다.
- `49dfdc0`의 GitHub Actions 일반 macOS와 UI 작업이 모두 통과했다. UI 로그에서 `testDarkWorkspace`, `testLightWorkspace`, `testFailedSaveAndBackupRecovery`를 확인했다. [CI 실행](https://github.com/jinzer0/vaulta/actions/runs/53032475081)

## 공증 빌드 12의 Git 서명과 SSH 인증서

- 공증 빌드 12의 CLI를 IP 송신을 차단한 Release VaultService에 연결해 열린 합성 금고를 확인했다. 같은 서비스가 Ed25519·ECDSA·RSA 키를 생성하고 금고에 담았다. 기본 Apple OpenSSH 10.3p1에서 공개키 세 개와 각 지문을 대조했다. 세 키 모두 `ssh-add -T`의 서명 거부와 별도 승인 후 서명 검증을 통과했다. 시험 서비스가 지문별 승인을 처리했고 금고 해시는 유지됐다.
- 빌드 12 배포 ZIP의 해시와 재추출한 앱 서명을 확인했다. 격리된 Release VaultService, 공증 CLI, Apple Git 2.54.0과 OpenSSH 10.3p1을 사용했다. 서비스는 합성 금고의 SSH 키만 내보냈다.
- 최초 Git 커밋의 서명을 거부하거나 승인 대기 중 금고를 잠그면 커밋이 생성되지 않았다. 서명된 커밋이 있는 경우에도 같은 실패는 기존 `HEAD`를 보존했다. 공증 CLI로 재인증하고 새 승인을 받은 커밋은 같은 합성 공개키와 허용 서명자 파일로 검증됐다.
- Git은 시험용 SSH 호스트 키를 확인하고 `127.0.0.1` 원격에서 로컬 `HEAD`와 같은 참조를 읽었다. 거부·승인 대기 중 잠금·잠금 상태에서는 공개키 인증에 실패했고 참조 출력이 비어 있었다. 재인증 후 새 승인에서 같은 참조를 읽었으며 금고 해시는 유지됐다.
- 같은 금고 키에 합성 CA가 발급한 인증서로 인증했다. SSH 서버가 인증서 사용을 수락한 뒤 OpenSSH의 서명 승인이 대기 중일 때 인증서가 만료됐다. 만료 후 동일한 요청을 승인하자 에이전트가 서명을 거부했고 Git 참조가 반환되지 않았다. 새 인증서와 새 승인으로 같은 `HEAD`를 다시 읽었다.
- 승인은 시험 서비스의 API로 처리했다. 별도의 공증 앱 실행에서는 잠긴 IPC까지 도달했지만 실제 AppKit 승인창을 손쉬운 사용 API에서 확인할 수 없어 Git과 연결한 데스크톱 시험은 미실행으로 남겼다.

## 빌드 12 합성 데이터 베타 준비

- [합성 베타 ZIP](device-checks.md#공증-빌드-12-합성-베타-자료)의 7개 항목을 검증했다. 두 금고를 네트워크 차단 프로세스에서 만들어 ZIP으로 묶은 뒤 재추출했다. 새 프로세스에서 서로의 암호로 열리지 않는지, 각 암호로 열었을 때 A와 B의 3건·1건이 분리되는지, 2페이지 PDF와 UTF-8 TXT의 바이트가 일치하는지 확인했다. 시험 순서와 결과 기록지를 포함했다. 참가자의 실제 베타 결과와 독립 검토 결과는 별도로 수집한다.

## 공증 빌드 12의 브라우저 대상 변경과 CLI 금고 선택

- Firefox 162.0.2의 헤드리스 일회용 프로필에 `51c8ad2` 제출 ZIP을 푼 개발용 확장을 연결했다. 공증 빌드 12의 번들 호스트를 통해 정상 페이지의 채우기 승인을 대기시킨 뒤 다른 HTTPS 포트로 이동하거나 다른 탭을 활성화했다. 대기 요청이 사라졌다. 오래된 승인을 다시 적용해도 이동한 페이지와 탭 전환 뒤 돌아온 페이지의 입력란은 비어 있었다.
- 시험 사이트 권한을 미리 부여한 상태에서도 HTTP 페이지에는 채우기가 제안되지 않았다. HTTPS 문서의 숨은 입력과 다른 출처의 iframe에서는 새 호스트 공개 요청이 없었고 입력란이 비어 있었다. 정상 HTTPS 페이지에서 새 승인을 받자 선택한 합성 계정만 채워졌고 금고 해시는 유지됐다.
- 같은 Firefox 제출본에서 합성 로그인 두 개 중 하나를 골라 사용자명 페이지와 비밀번호 페이지에 각각 채웠다. 서명 호스트의 두 승인에는 선택한 항목의 사용자명과 비밀번호가 각각 따로 요청됐다. 두 번째 페이지에서도 선택이 이어졌으며 실제 2분 제한이 지나자 선택 표시만 사라졌다. 두 계정은 계속 목록에 있었고 자동 입력 없이 금고 해시가 유지됐다.
- Firefox 제출본의 사용자 필드 매핑에서 이름과 ID가 같은 두 입력이나 서로 다른 폼의 입력을 고르면 서명 호스트에 공개 요청이 전달되기 전에 중단됐다. 유효한 요청에서도 승인 대기 중 입력 요소를 같은 속성의 새 요소로 바꾸자 승인 후 값을 쓰지 않았다. 새 승인으로 ID·이름·autocomplete에 매핑한 세 필드만 채웠고 다른 입력과 금고 해시는 유지됐다.
- 정식 Chrome 159.0.8154.113의 일회용 헤드리스 프로필과 같은 배치의 Chrome 제출 ZIP에서 서명 호스트가 전달한 분할 OTP를 실제 만료 경계까지 보류했다. 만료 후 여섯 칸이 모두 비어 있고 입력·변경 이벤트가 0건임을 확인했다. 새 승인 뒤 여섯 칸의 값이 해당 구간의 합성 기준값과 일치했고 금고 해시는 유지됐다.
- 공증 빌드 12의 CLI와 IP 송신을 차단한 Release 서비스에서 합성 금고 두 개를 열었다. 명령행 `--vault`, `VAULTA_VAULT`, 설정 파일 순으로 선택을 적용했다. 잠금·재열기 뒤 이전 선택값은 종료 코드 3과 빈 표준 출력으로 거부됐다. `status --all`에서 새 핸들을 찾을 수 있었고 새 옵션이나 환경 변수로 두 금고를 각각 조회했다. 설정과 금고 해시는 유지됐으며 진단에 경로나 합성 비밀번호가 나오지 않았다.

## 기존 로그인 수정과 메모 줄바꿈

- `0f0dd3b`의 GitHub Actions 라이트·다크 시험에서 URL 수정은 통과했고 메모의 편집기 접근성 값은 저장 전에 기대값과 달랐다. 같은 커밋의 Swift 시험에서 두 줄 메모의 저장·재열기는 통과했다. [수정 전 CI](https://github.com/jinzer0/vaulta/actions/runs/53040972852)
- `389cd8f`에서 메모를 여러 줄 `TextEditor`로 편집하도록 변경했다. macOS 15의 CI 빌드로 라이트·다크 두 모드에서 기존 로그인 제목·사용자명·비밀번호·URL 순서·여러 줄 메모를 수정했다. 저장 전과 앱을 다시 열었을 때 줄바꿈을 포함한 메모 값이 일치했다. 기존 메모는 공개 동작 전까지 편집기에 표시되지 않았고, 다시 연 항목의 비밀번호는 공개 동작 후에만 보였다. 라이트·다크·저장 실패 후 백업 복구 XCUITest가 모두 통과했다. 메모 편집기 변경은 공증 빌드 12 이후의 소스에 있다. [macOS UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53042448237/job/164244909661)
- 같은 커밋의 일반 macOS 작업도 완료됐다. Swift 시험 57개, 배포 제어 시험 112개, Playwright 시험 49개와 제품 서비스 연동 시험 7개가 통과했다. 실행 조건에 따라 Playwright 시험 9개를 건너뛰었다. KeePassXC 2.8.0과 MacPass 0.8.2의 KDBX 왕복, 최적화 번들 및 의존성 점검도 통과했다. [일반 macOS 작업](https://github.com/jinzer0/vaulta/actions/runs/53042448237/job/164244909271)

## 공증 빌드 12의 CLI 필드 공개 범위 검증

- 재추출한 공증 CLI를 IP 송신을 차단한 Release 시험 서비스에 연결했다. 서비스는 요청 프로세스와 항목 ID, 승인창에 나오는 필드 목록을 대조했다. 선택한 사용자명만 포함한 JSON과 템플릿 바이트를 `/bin/cat`으로 받아 확인했다.
- 선택 범위를 벗어난 비밀번호·메모 템플릿과 개인키 요청 네 가지는 승인 요청을 만들기 전에 빈 출력으로 거부됐다. 비밀번호 공개를 거부하면 출력도 없었고, 별도 승인 후에는 비밀번호만 전달됐다. 기본 필드 다섯 개에는 비밀번호와 메모가 없었고 금고 해시는 유지됐다.

## 공증 빌드 12의 복합 키 파일 교차 검증

- 공증 CLI와 IP 송신을 차단한 Release 시험 서비스로 암호와 32바이트 합성 키 파일을 사용하는 금고를 만들었다. 같은 키를 바이너리, 64자 16진수, XML 버전 1·2로 각각 표현했다. Vaulta와 KeePassXC 2.8.0이 네 형식 모두에서 같은 금고를 열고 같은 계정값을 읽었다.
- 키 파일 누락, 다른 바이너리 키, 검사값이 틀린 XML 2 키, 틀린 암호로는 공증 CLI가 열기를 거부했다. 네 경우 모두 표준 출력이 비었고 열린 세션이 없었다. KeePassXC가 별도로 생성한 암호·키 파일 조합의 금고도 공증 CLI로 열어 합성 계정값을 확인했다. 조회와 실패 시도 뒤 두 금고의 암호화 파일 해시가 유지됐다.

## 보안 메모와 일반 비밀의 macOS UI 검증

- GitHub Actions의 macOS 15에서 `e02fe9f`의 실제 앱 창으로 보안 메모와 일반 비밀을 각각 생성하고 수정했다. 재실행 후 빠른 검색에서 두 항목을 다시 열었다. 가려진 상태의 접근성 트리에 합성 보호값이 없었고, 공개 후 예상한 값이 보였으며 다시 숨길 수 있었다. `testPrivateRecordMaskingAndReopen`과 기존 라이트·다크·백업 복구 XCUITest가 통과했다. [macOS UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53045014507/job/164253449295)
- 같은 실행의 분류와 휴지통 시험은 저장 뒤 목록 확인, 생성기 시험은 불가능한 조합의 오류·미리보기·적용 버튼 상태를 함께 확인하는 단계에서 실패했다. 이 세 케이스는 재시험 결과를 별도로 기록한다.
- `59c4adb`의 재시험에서도 보안 메모·일반 비밀과 기존 라이트·다크·백업 복구 시험은 통과했다. 분류 시험은 즐겨찾기 토글, 휴지통 시험은 활성 목록에서 두 시험 항목을 이동한 뒤 휴지통 목록 확인에 실패했다. 생성기는 불가능한 조합의 오류 표시와 사용자명 적용을 통과했고, 문구 적용과 저장 조작 뒤 상세의 가림 확인에서 실패했다. [macOS UI 재시험](https://github.com/jinzer0/vaulta/actions/runs/53047093988/job/164260248003)
- 같은 커밋의 일반 macOS 작업은 최적화 앱, MacPass·KeePassXC 호환성, Swift 시험 57개와 배포 제어 시험 114개를 통과했다. Playwright 49개와 제품 서비스 연동 7개가 통과했고 실행 조건에 따라 Playwright 9개를 건너뛰었다. [일반 macOS 작업](https://github.com/jinzer0/vaulta/actions/runs/53047093988/job/164260248282)

## 별도 macOS 러너와 OS 계정에서의 백업 복원

- `d8d1bc4`의 GitHub Actions에서 독립된 Apple Silicon macOS 15 러너 두 개를 사용했다. 첫 러너에서 합성 금고의 항목을 편집·삭제하고 암호화 백업을 만들었다. 원본과 기존 시험 홈을 제거한 뒤 복원 대조를 통과한 백업과 시험 항목 ID만 전달했다. [내보내기 작업](https://github.com/jinzer0/vaulta/actions/runs/53045951557/job/164256508248)
- 두 번째 러너는 백업의 SHA-256을 대조했다. 처음 시도에서는 계정 전환 전 `nobody`의 전용 폴더에 들어가 권한 오류가 났다. 수정 후 계정 전환을 먼저 하고 실행 시 UID가 호출자와 다른지 확인했다. 같은 Swift 브리지의 복원 시험에서 틀린 암호 거부, 항목 ID·편집 상태·삭제 상태·OTP·첨부 바이트 대조가 통과했다. 네트워크 차단은 복원 프로세스에서 검증했다. [복원 작업](https://github.com/jinzer0/vaulta/actions/runs/53045951557/job/164260047454)

## 미리보기 Spotlight와 충돌 보고서 확인

- 빌드 12와 같은 `AttachmentPreview.swift`를 macOS 시험 실행기에 연결했다. 별도로 저장한 TXT·PDF 대조군의 합성 표식을 Spotlight 전역 내용 검색에서 각각 찾았다. 입력만 메모리로 받은 TXT·PDF 두 건은 실제 렌더러에서 열었다. 25초 동안 전역 내용 검색에서 두 표식 모두 발견되지 않았고 시험 홈에는 새 파일이 없었다. 마지막 검색에서도 대조군 두 건을 찾았다.
- 별도의 시험 실행기는 TXT·PDF 렌더링을 모두 마친 뒤 `SIGABRT`로 종료했다. 생성된 macOS 충돌 보고서의 PID를 대조했고 두 합성 내용 표식은 보고서에서 발견되지 않았다. 공증 앱의 창 동작은 빌드 11에서 따로 시험했다.

## 공증 빌드 12의 개발자 항목 저장과 재열기

- 재추출한 공증 CLI와 IP 송신을 차단한 Release 시험 서비스로 합성 API 키·토큰·DB URL 항목을 하나씩 저장했다. 토큰의 범위만 수정하고 금고를 잠갔다. 새 시험 홈으로 암호화 파일만 복사해 새 서비스에서 열고 동일 항목 ID·유형·비밀 필드와 서비스·범위·만료일을 대조했다. 세 항목의 메타데이터는 각각 보호 필드로 유지됐고 검색 요약에서 비밀·메타데이터 값이 발견되지 않았다. 원본과 복사본의 해시는 그대로였다.

## 다른 macOS 러너에서 전체 첨부 복원

- `a178c37`의 확장 백업 시험에서 첫 Apple Silicon macOS 15 러너가 합성 항목 네 건을 만들었다. 한 건은 영구 삭제하고 다른 한 건은 휴지통에 남긴 뒤 암호화 백업을 만들었다. 두 번째 러너는 백업 SHA-256을 대조하고 `nobody` 계정에서 네트워크를 차단한 채 복원했다. 새 시험 디렉터리에는 백업에서 가져온 금고만 있었고 이전 스냅샷은 없었다. [백업 생성 작업](https://github.com/jinzer0/vaulta/actions/runs/53048106961/job/164263568686) · [별도 계정 복원 작업](https://github.com/jinzer0/vaulta/actions/runs/53048106961/job/164264412372)
- 활성 항목 두 건과 휴지통 항목 한 건의 ID가 일치했고 영구 삭제한 항목은 조회되지 않았다. 첨부 7건의 연결·이름·MIME·길이·바이트를 항목 상세와 개별 첨부 조회에서 각각 대조했다. 이름이 같고 내용이 다른 첨부, 여러 항목이 공유한 바이트, 유니코드 이름과 빈 첨부를 포함했다.

## 실제 네트워크 볼륨의 첨부 다운로드 차단

- 이 Mac에서 읽기 전용 루프백 WebDAV 볼륨을 macOS 기본 드라이버로 마운트했다. 제품의 첨부 읽기 코드는 시험 파일을 네트워크 볼륨의 일반 파일로 판별했다. 로컬 파일을 앞에 둔 혼합 큐도 사전 검사와 읽기에서 거부됐고, 진행률 콜백이 호출되지 않았다. `LocalFile.read`도 같은 파일을 거부했다. 같은 크기의 로컬 대조군은 두 경로로 열렸다.
- WebDAV 서버에서 거부 단계의 합성 파일 본문 GET은 0건이었다. 뒤이어 같은 파일을 직접 읽자 GET과 정확한 시험 바이트를 확인했다. [Swift 브리지 빌드](../scripts/build-bridge.sh) 후 [`python3 tests/offline/attachment-network.py`](../tests/offline/attachment-network.py)로 이 시험을 실행한다. 종료할 때 임시 볼륨을 분리한다.

## 공증 빌드 12의 실제 유휴 만료

- 재추출한 공증 CLI를 IP 송신을 차단한 Release 시험 서비스에 연결했다. 합성 금고 두 개를 6초와 40초 유휴 제한으로 열었다. 마지막 조회에서 6.13초 뒤 짧은 세션이 만료됐고, 긴 세션은 조회할 수 있었다. 만료된 선택으로는 승인 요청이 생기지 않았고 표준 출력은 비어 있었다.
- 짧은 금고를 다시 열자 새 세션이 생성됐다. 이전 선택은 계속 거부됐고 새 승인에서는 요청한 사용자명만 반환됐다. 두 금고의 암호화 파일 해시는 유지됐다. 이 실행의 자동 잠금은 유휴 제한에 해당한다.

## 사용자 필드와 개발자 항목 및 OTP의 macOS UI 검증

- `a178c37`의 macOS 15 UI 작업에서 보안 메모와 일반 비밀에 보호된 사용자 필드를 추가하고 본문과 사용자 필드를 각각 수정했다. 재실행 후 값과 필드 유형·보호 토글을 대조했고 선택한 필드를 공개한 동안에도 다른 보호값은 가려졌다. API 키·토큰·DB URL은 서비스·범위·만료일과 토큰의 범위 수정이 유지됐고 상세와 편집기의 가림 상태를 확인했다.
- OTP 수동 입력에서 같은 길이의 잘못된 Base32가 오류를 표시했다. SHA-256·31초·8자리로 등록한 뒤 화면에 표시된 코드와 카운트다운을 독립 기준값과 대조했다. 실제 기간 경계의 새 코드와 앱 재실행 뒤 표시도 통과했다.
- 전체 9개 중 위 세 케이스와 라이트·다크·백업 복구가 통과했다. 분류·생성기·휴지통은 이전에 기록한 위치에서 실패했고 `76ef8d7`에서 해당 경로를 다시 시험한다. [macOS UI 실행](https://github.com/jinzer0/vaulta/actions/runs/53048106941/job/164263568864)

## 공증 빌드 12 CLI 실패 진단

- 배포 ZIP의 해시와 서명을 대조했다. 같은 번들의 CLI를 격리한 Release VaultService에 연결해 잘못된 설정과 입력, 만료된 금고 선택, 승인 및 읽기 전용 거부, 서비스 연결 실패, 틀린 비밀번호, 닫힌 출력 파이프를 재현했다. 종료 코드 2–7과 정해진 오류 문구가 일치했고 관측 가능한 표준 출력은 비어 있었다. 금고의 해시는 유지됐다.
- 15개 CLI 프로세스와 공개 대조 표식을 낸 시험 서비스를 macOS 통합 로그에서 조회했다. 공개 표식은 수집됐고 합성 비밀 표식은 수집한 로그에서 발견되지 않았다. 합성 금고의 잠금 해제 승인 대기 중 `SIGABRT`로 중단한 시험 CLI의 PID와 macOS 충돌 보고서를 대조했다. 보고서에서 합성 비밀 표식이 발견되지 않았고 시험 보고서를 제거했다.

## 배포 대상 메타데이터와 파일 사전 검증

- 보관된 공증 ZIP 1–12의 SHA-256을 [기기 시험 도구](../scripts/test-device-offline.sh)에 고정한 값과 대조했다. 12개 앱의 Info.plist와 앱 본체 및 번들 도구 `native-host`·`vaulta`의 Mach-O 로드 명령을 확인했다. 세 실행 파일은 모든 빌드에서 arm64였고 Info.plist와 Mach-O의 최소 버전은 macOS 14.0이었다. macOS 14 실기기 실행은 별도다.
- 개발용과 최적화 앱 양쪽에 같은 배포 대상 검사를 추가했다. 기존 로컬 번들은 통과했고, macOS 15.0을 최소 버전으로 링크한 합성 도우미를 넣은 시험용 사본은 해당 도우미의 불일치로 실패했다.
- 11·12 오프라인 시험 키트의 외부 해시를 확인하고 재추출했다. `--check-kit --pair 11-12`에서 두 ZIP과 스크립트 네 개의 해시, 실행 권한 및 시험 도구를 점검했다. 빌드 12 앱 ZIP과 `51c8ad2`의 Chrome·Firefox 제출 ZIP은 번들 고지 바이트 대조를 통과했다.
- `76ef8d7`의 일반 macOS 작업이 성공했다. Swift 57개, 배포 제어 114개, Playwright 49개와 제품 서비스 연동 7개가 통과했다. 일반 Playwright 작업은 환경 조건이 다른 시험 9개를 건너뛰었다. [일반 macOS 작업](https://github.com/jinzer0/vaulta/actions/runs/53049263962/job/164267346637)

## 분류와 생성기 재시험

- `76ef8d7`의 macOS UI 작업에서 전체 9개 중 7개가 통과했다. 생성기 시험은 길이, 문자군과 제외, 불가능한 조합의 오류·적용 차단, 엔트로피 표시, 사용자명·PIN·문구 전환과 편집기 적용을 확인했다. 저장한 문구는 기본 가림과 명시적 공개 후 비교를 통과했다.
- 분류 시험은 태그·즐겨찾기의 변경과 재실행, 최근 사용 정렬과 선택을 모두 통과한 뒤 폴더 관리창의 선택기에서 멈췄다. 휴지통 시험은 목록에서 두 합성 항목을 각각 이동한 뒤 휴지통 목록 전환에서 멈췄다. 폴더 이동과 휴지통 복원·삭제는 재시험이 필요하다. [macOS UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53049263962/job/164267346263)

## 공증 빌드 12의 두 프로세스 편집과 재시도

- 공증 빌드 12의 서명된 CLI와 별도 홈·소켓을 쓰는 Release VaultService 프로세스 두 개로 같은 합성 금고를 열었다. 두 서비스와 CLI의 IP 송신을 막았다. 첫 서비스가 항목을 저장한 뒤 이전 버전을 연 두 번째 서비스에서 같은 항목을 저장하려 하자 CLI가 종료 코드 6과 빈 표준 출력으로 거부했다. 현재 파일의 inode·해시와 기존 백업 두 개의 해시는 유지됐다.
- 두 번째 서비스에서 잠그고 다시 열자 먼저 저장한 값으로 읽혔다. 새 세션에서 편집을 저장했고 첫 서비스도 잠금 후 다시 열어 새 값을 확인했다. 두 Vaulta 서비스가 순차로 저장한 시험이다. 파일 잠금을 무시하는 외부 편집기의 최종 교체 경합은 별도다.

## 호스팅 macOS의 전역 빠른 검색과 OTP 복사

- `c9e511e`의 일반 macOS 작업은 Swift 58개, 배포 제어 115개, Playwright 49개, 제품 서비스 연동 7개를 통과했다. 일반 Playwright 작업은 환경 조건이 다른 시험 9개를 건너뛰었다. [일반 macOS 작업](https://github.com/jinzer0/vaulta/actions/runs/53050199393/job/164270408285)
- 같은 커밋의 UI 작업에서 Finder가 실제 전면 앱인 상태로 ⌃⌥Space를 입력했다. Vaulta가 전면으로 돌아왔고 빠른 검색의 초기 키보드 포커스, 정확한 검색 결과, Enter 뒤 가려진 상세, Tab·Space로 해당 항목을 편집하는 흐름을 확인했다. 결과 로그의 `Hosted global shortcut PASS`를 확인했다. [macOS UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53050199393/job/164270408515)
- 앱 재실행 뒤 현재 SHA-256·31초·8자리 OTP를 Mac의 시스템 클립보드에 복사했다. 독립 계산값과 복사값이 일치했고 복사값의 수명이 끝나기 전에 ⌘L로 금고를 잠그자 클립보드가 비었다. 결과 로그의 `Hosted OTP clipboard PASS`를 확인했다. 전체 UI는 9개 중 7개를 통과했다. 이 커밋의 폴더 선택기와 휴지통 전환은 이전 위치에서 실패했다. [macOS UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53050199393/job/164270408515)
- `2f22faf`에서 분리한 기본 UI 작업은 라이트, 다크, 저장 실패 후 백업 복구 3개 및 Finder 전역 단축키를 모두 통과했다. 일반 작업은 Swift 58개, 배포 제어 116개, Playwright 49개와 제품 서비스 연동 7개가 통과했다. Playwright 9개는 환경에 따라 건너뛰었다. [기본 macOS UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53050812897/job/164272479310) · [일반 macOS 작업](https://github.com/jinzer0/vaulta/actions/runs/53050812897/job/164272478863)
- 분리한 상세 UI는 비밀 항목·생성기·개발자 항목·OTP 4개와 시스템 클립보드 판정을 통과했다. 폴더 선택기와 휴지통은 이전 실행과 같은 위치에서 실패했다. 두 경로의 수정본 `8f8a81a`는 상세 UI 러너에서 실행을 시작했다. [이전 상세 macOS UI](https://github.com/jinzer0/vaulta/actions/runs/53050812897/job/164272479435) · [수정본 상세 macOS UI](https://github.com/jinzer0/vaulta/actions/runs/53051779771/job/164275667414)

## 복구 자료 UI의 첫 호스팅 시험

- `54d9a55`의 기본 UI는 라이트·다크 모드와 백업 복구 3개, 실제 Finder 전역 단축키 검증을 통과했다. [기본 macOS UI](https://github.com/jinzer0/vaulta/actions/runs/53051235543/job/164273888708)
- 상세 UI는 7개 중 비밀 항목·생성기·개발자 항목·OTP 4개와 실제 OTP 클립보드 판정을 통과했다. 새 복구 자료 시험은 섹션을 펼치는 조작 뒤 첫 보안 입력란을 찾는 위치에서 멈췄다. 자료 입력, 가림과 개별 공개·숨기기, 재실행 후 복원까지 도달하지 못했다. 폴더 선택기·휴지통은 후속 수정이 포함되기 전과 같은 위치에서 실패했다. [상세 macOS UI](https://github.com/jinzer0/vaulta/actions/runs/53051235543/job/164273888964)

- 후속 수정은 복구 섹션이 펼쳐진 상태를 먼저 확인하고 보안 입력란을 고정 식별자로 찾아 실제 입력 가능한지 검증한다. 섹션 확장·보안 입력란 역할·클릭 가능 여부를 서로 다른 실패 위치로 기록한다. Swift 시험 58개와 Xcode의 UI 시험 빌드가 통과했다. 호스팅 UI에서 재확인이 필요하다.
- 폴더·휴지통 수정이 담긴 `8f8a81a`의 기본 UI도 라이트·다크·백업 복구 3개와 Finder 전역 단축키를 통과했다. [기본 macOS UI](https://github.com/jinzer0/vaulta/actions/runs/53051779771/job/164275667172)

## 중첩 폴더 이동과 휴지통 복원·삭제

- `8f8a81a`의 호스팅 macOS 15에서 폴더 관리창 선택기로 상위 폴더를 골라 옮겼다. 사이드바에 새 경로가 나타났고 기존 경로가 사라졌다. 이동 직후 목록은 대상 폴더로 전환됐고, 앱 재실행 후 하위 항목의 정확한 경로를 확인했다. 태그·즐겨찾기·최근 사용 정렬 시험도 통과했다.
- 같은 실행에서 휴지통으로 이동한 항목을 복원한 뒤 다시 옮겼다. 실제 영구 삭제 확인창에서 취소하면 항목이 유지됐다. 새 확인에서 삭제한 뒤 앱을 재실행하자 대상만 사라졌고 휴지통 및 전체 목록의 비교 항목은 각각 남았다.
- 상세 UI는 총 7개 중 6개와 OTP 클립보드 판정을 통과했다. 남은 복구 자료 시험은 이 실행에 보안 입력란 후속 수정이 포함되기 전과 같은 위치에서 실패했다. [상세 macOS UI](https://github.com/jinzer0/vaulta/actions/runs/53051779771/job/164275667414)
- 같은 커밋의 일반 macOS는 Swift 58개, 배포 제어 117개, Playwright 49개와 제품 서비스 연동 7개를 통과했다. Playwright 9개는 환경에 따라 건너뛰었다. [일반 macOS 작업](https://github.com/jinzer0/vaulta/actions/runs/53051779771/job/164275667501)

## 복구 자료 섹션 조작 재시험

- `4d5bbd4`의 독립 복구 자료 UI 작업은 클릭 뒤 섹션 안의 내용이 접근성 트리에 나타나기를 기다리는 위치에서 실패했다. 보안 입력을 시도하기 전에 멈췄으므로 공개·숨기기와 재열기까지 진행되지 않았다. [복구 자료 UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53055240868/job/164286892083)
- 같은 커밋의 일반 macOS는 Swift 58개, 배포 제어 117개, Playwright 49개와 제품 서비스 연동 7개를 통과했다. 기본 UI 3개와 상세 UI 6개가 모두 통과했고 Finder 단축키와 OTP 클립보드도 재확인했다. Playwright 9개는 환경에 따라 건너뛰었다. [일반 macOS](https://github.com/jinzer0/vaulta/actions/runs/53055240868/job/164286891783) · [기본 UI](https://github.com/jinzer0/vaulta/actions/runs/53055240868/job/164286892237) · [상세 UI](https://github.com/jinzer0/vaulta/actions/runs/53055240868/job/164286892123)

- 후속 수정에서 복구 섹션과 이전 코드 묶음의 헤더에 전용 버튼과 접근성 펼침 상태를 지정했다. UI 시험은 정확한 버튼을 한 번 클릭하고 펼침 상태와 내부 콘텐츠를 각기 확인한다. Swift 시험 58개와 XCUITest 빌드는 통과했다. 호스팅 재시험은 별도다.
- `9f2bc9a`의 재시험은 조작하기 전에 펼침 버튼의 클릭 가능 여부를 검사하는 위치에서 실패했다. 당시 결과로는 식별자가 없었는지, 버튼 역할로 나타나지 않았는지, 또는 클릭할 수 없었는지 구분할 수 없었다. [복구 자료 UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53056053802/job/164289520925)

- `9f2bc9a`의 상세 UI는 6개 모두 통과했고 OTP 시스템 클립보드 판정도 통과했다. 복구 자료의 후속 수정은 독립 버튼으로 섹션을 제어하고, UI 시험에서 식별자·버튼 역할·클릭 가능 상태를 구분해 확인한다. 고정 진단만 기록하는 시험 22개와 Swift 시험 58개, XCUITest 빌드가 통과했다. [상세 UI](https://github.com/jinzer0/vaulta/actions/runs/53056053802/job/164289520636)
- `ac6b96b`의 전용 UI 시험은 섹션 펼치기와 보안 입력란, 첫 코드 추가 뒤 미사용 수 1개를 확인했다. 다음 사용됨 토글을 찾는 위치에서 실패했다. 코드 재발급, 저장과 재실행 뒤 가림·공개·숨기기는 이 실행에서 확인되지 않았다. [복구 자료 UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53057631860/job/164294625247)

- 후속 수정은 사용됨 토글에 코드 순번으로 정한 고정 식별자를 붙여 실제 조작을 검증한다. Swift 시험 58개와 UI 시험 빌드는 통과했다. 호스팅 재실행 결과는 대기 중이다.

## 공개 전에 남은 일

1. [설계](security-design.md)와 [기술 선택](compatibility.md)의 검증 근거를 검토하고 [배포물별 재배포 조건과 고지](release.md)를 최종 확인한다. 빌드 3의 Apache-2.0 원문과 EFF 고지, macOS 의존성 292행의 고지가 해당 소스와 일치했다. `6d9c3a4`에서 Rolldown·Vite 고지를, `51f676d`에서 Public Suffix List의 플랫폼별 출처와 Go·Rust 표준 라이브러리 고지를 추가했다. 두 브라우저 빌드의 고지와 공증 빌드 4의 고지를 생성 결과와 바이트 단위로 대조했다. [확장의 Public Suffix List 원문](https://github.com/publicsuffix/list/blob/12c041cdee5e0c1f58bbb79e9b5bb8866d556023/public_suffix_list.dat) · [macOS의 Public Suffix List 원문](https://github.com/1Password/passkey-rs/blob/d619c62515ed34a62152393e2d341023726b4433/public-suffix/public_suffix_list.dat)
2. [검증 대장](validation.md)의 미확인 항목을 재시험한다. 외부 KDBX 원본은 읽기 전용이다. 지원하는 4.x 문서는 별도 편집본을 사용할 수 있다. 패스키는 [협력 사이트](../apps/extension/tests/passkeys.md)에 한정하고 첨부는 로컬 파일만 지원한다.
3. [기기 시험](device-checks.md)에서 공증된 두 빌드의 오프라인 설치와 [업데이트·원복](updates.md)을 확인한다. Auto-Type 중 실제 화면 잠금과 재열기 뒤 미재개는 공증 빌드 10에서 재시험했다. 이미 이 서명을 평가한 적이 없는 환경에서 오프라인 첫 실행을 확인한다. 브라우저 스토어에서 배포된 확장도 별도로 검증한다. 소유자는 `Hidden` 표시 확인 뒤 추가 VoiceOver 음성 시험을 생략하기로 했다.
4. [비공개 신고](../SECURITY.md) 전용 채널이 미확정이라 검증을 보류했다. 확정 후 합성 신고로 접근 제한과 접수·회신을 확인한다. 합성 데이터 사용자 베타, 독립 보안 검토와 재시험을 거쳐 단계별 이슈에 민감정보를 제거한 증거를 남긴다.
