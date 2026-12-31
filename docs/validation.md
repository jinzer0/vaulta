# M1 검증 대장

[로드맵 #1](https://github.com/jinzer0/vaulta/issues/1)과 [구현 계획](milestone-1.md)의 요구사항을 단계별로 추적한다. **공개 출시 보류.** 자동 시험은 표의 ‘확인한 범위’만 입증한다. ‘미실행’은 작성했지만 실행하지 못한 시험, ‘구현만’은 코드로만 확인한 동작이다. 합성 데이터 사용자 베타, 독립 보안 검토와 재시험은 남아 있다.

소유자가 승인한 Phase 0–5 중 이 대장은 M1의 Phase 0–4만 다룬다. Phase 5는 M2에 속한다. 단계 승인은 시험 판정에 반영하지 않는다.

## 재현과 판정

- [환경과 실행 절차](release.md)를 따라 합성 데이터로 [`scripts/verify.sh`](../scripts/verify.sh)를 실행한다. `VAULTA_TEST_PYTHON`이 있어야 Git 원격 시험을, `KEEPASSXC_CLI`와 `MACPASS_APP`이 모두 있어야 두 외부 앱의 저장 시험을 재현한다. `VAULTA_FETCH_KDBX_CORPUS=1` 또는 `VAULTA_TEST_KDBX_CORPUS`로 상위 프로젝트 합성 자료를, `VAULTA_TEST_DISK_FULL=1`로 임시 볼륨을 사용한다. 생략한 경로는 미검증으로 기록한다.
- 시험 이름을 누르면 검사 조건을 담은 소스가 열린다. 일반 Rust 시험은 루트에서 `cargo test --locked --workspace 시험명`으로 실행한다. 앱 빌드 후 `swift test --package-path apps/macos --filter 시험명`, 확장 빌드 후 `npm --prefix apps/extension run e2e -- --grep "시험명 일부"`로 개별 실행한다. 확장 단위 시험은 `npm --prefix apps/extension test`로 실행한다.
- [XCUITest](../tests/macos-ui/README.md)는 전체 Xcode와 로그인된 시험 데스크톱에서 `scripts/ui-test.sh`로 실행한다. Swift 모델 시험과 GUI 시험 결과를 따로 기록한다. [실기기 시험지](device-checks.md)와 [출시 점검](release.md)에 따라 이슈별로 커밋, OS·앱 버전, 시나리오, 예상값과 관측값, 민감정보를 제거한 증거 링크와 제한을 남긴다.

macOS 27.0 arm64에서 시험했다. 공증 빌드 10은 실제 화면 잠금 중 Auto-Type 입력의 중단과 해제 뒤 미재개를 통과했다. 공증 빌드 11→12는 업데이트 프로세스의 IP 송신을 차단한 상태에서 교체와 원복을 통과했다. 처음 평가하는 Mac에서 기기 전체를 오프라인으로 둔 Finder 첫 실행·교체·원복이 남아 있다. [검증 결과](verification-results.md) · [최신 일반 macOS 및 UI 작업](https://github.com/jinzer0/vaulta/actions/runs/53042448237)

## 0 · [설계와 배포 정책 #2](https://github.com/jinzer0/vaulta/issues/2)

[비교 기록](references.md)과 [보안 설계](security-design.md), [파일 호환성](compatibility.md)은 검토 자료다. 경쟁 제품별 실기기 비교가 남아 있다.

| 단계 | ID | 요구사항 | 확인한 범위와 근거 | 남은 확인·제한 |
|---|---|---|---|---|
| 0 | A11 | 무료 기능과 재배포 | [무료 범위](release.md) 문서화. [고지 검사](../tests/test_notices.py)에서 앱과 확장 두 종류의 [Apache 2.0 원문](../LICENSE), 런타임 목록·라이선스와 수정 코덱 고지 확인. [공증 빌드 12와 확장 제출 ZIP](verification-results.md#공증-빌드-12와-확장-제출본의-재배포-고지)의 고지·소스 커밋·잠금 파일 대조. 빌드 12의 생성 바인딩을 포함한 소스 ZIP 재추출 검증 | 배포 채널의 소스 접근, 최종 재배포 검토 |
| 0 | M10 | 배포 검증 | [임시 서명본 변조 거부][release], [로그 검사](../tests/test_logging.py), 의존성 감사. [업데이트 시험](../tests/test_update.py)에서 실제 디렉터리 교환·복원, 정상 서명 판정은 모의 처리. [공증 빌드 검증](verification-results.md)에서 ZIP 재추출, Gatekeeper, 변조·다른 팀·같은 빌드 거부 확인. [공증 빌드 1→2부터 6→7까지](updates.md) 이 Mac에서 실제 교체와 교체 후 검사 실패 원복. 고정 ZIP의 1→2와 6→7은 업데이트 프로세스의 네트워크 차단 상태에서도 확인. [공증 빌드 10→11](updates.md#공증-빌드-10에서-11로-업데이트)의 교체와 실패 후 원복은 표준 경로와 업데이트 프로세스 IP 송신 차단에서 확인. [공증 빌드 12 재추출](verification-results.md#공증-빌드-12의-배포-등록과-cli-첨부-복원)로 앱과 두 도구의 arm64·macOS 14.0 지정, 서명과 티켓·Gatekeeper 확인. [11→12](updates.md#공증-빌드-11에서-12로-업데이트)는 표준 경로와 업데이트 프로세스 IP 송신 차단 상태에서 교체와 원복 확인. | 처음 평가하는 Mac이나 VM의 오프라인 첫 실행·교체·원복, 확장 스토어 서명·롤백, [비공개 신고](../SECURITY.md) 전용 채널 확정 후 합성 신고로 접근 제한·접수·회신 검증 |

## 1 · [금고 코어 #3](https://github.com/jinzer0/vaulta/issues/3)

[세션과 검색](../crates/vault-core/src/session.rs), [KDBX 매핑](../crates/vault-kdbx/README.md), [저장과 백업](../crates/vault-store/src/lib.rs)을 분리해 시험한다.

| 단계 | ID | 요구사항 | 확인한 범위와 근거 | 남은 확인·제한 |
|---|---|---|---|---|
| 1 | A01 | 계정 없이 금고 생성 | [`scripts/test-offline.sh`](../scripts/test-offline.sh) 네트워크를 차단한 Swift 프로세스 세 개에서 KDBX만 옮겨 저장·재열기 | GUI 재실행은 A07 참조 |
| 1 | A03 | KDBX 생성·저장·교차 열기 | [`external_edit_is_readable_and_never_overwritten`][external] 외부 저장본을 읽어 별도 사본을 만들고 변경 후 외부 도구로 재편집. [`externalCopyThroughBridge`][copytest] Swift에서 원본 불변 확인 | 3.1과 외부 원본은 읽기 전용. [4.x 사본 조건](compatibility.md) 확인 |
| 1 | A04 | 오프라인 검색·OTP | [네트워크 차단 시험](../tests/offline/Offline.swift) URL 검색, 59초 기준 OTP 일치, 잠금 후 조회 거부 | 차단은 시험 프로세스에만 적용 |
| 1 | A05 | 항목 추가·수정·삭제 | [오프라인 재시작](../tests/offline/Offline.swift) 후 수정·삭제·미변경 항목과 휴지통 대조. [`a_stale_editor_cannot_overwrite_a_newer_password_or_attachment`][core] 충돌 거부. [공증 CLI 12와 두 Release 서비스](verification-results.md#공증-빌드-12의-두-프로세스-편집과-재시도)에서 첫 저장 후 이전 세션의 덮어쓰기 거부, 원본·백업 보존과 재인증 뒤 새 저장 확인 | 파일 잠금을 무시하는 외부 편집기의 최종 교체 경합 |
| 1 | B07 | 사용자 필드 보존 | [`native_round_trip_and_rekey`][codec] 텍스트·숨김·불리언·링크의 이름·값·보호 속성 일치. [제품 왕복][external]에서 외부 저장본과 사본 전체 모델 대조 | 상대 앱에서 이미 제거한 데이터는 복원되지 않음 |
| 1 | C01 | 비밀번호와 파일 암호화 | [`offline_session_reopen_and_secret_boundaries`][core] 오입력 거부, 파일에 합성 비밀값 없음 | 검사는 지정한 표식에 한정 |
| 1 | C02 | KDF·암호 조합 | [`compatibility_gates_and_parameter_matrix`][kdbx] 4.0·4.1 설정 유지. [`unsupported_cipher_and_kdf_leave_source_untouched`][core]에서 KeepassXCR 0.3.1로 쓰고 재열기한 [Twofish KDBX 4.1](../crates/vault-core/tests/fixtures/twofish-4.1.kdbx.bin)과 변경한 헤더 3종을 검사했다. 미지원 판정 뒤 세션·백업이 생기지 않고 파일·inode·수정 시각이 유지됐다. | Twofish 본문은 Vaulta의 지원 범위 밖이며 다른 미지원 KDF는 헤더로 검사 |
| 1 | C03 | 복합 키 | [`rotate_restore_and_composite_factor`][core] 키 파일 누락·오류 시 잠금 유지, 정상 조합만 허용. [공증 빌드 12와 KeePassXC](verification-results.md#공증-빌드-12의-복합-키-파일-교차-검증)에서 32바이트, 64자 16진수, XML 1·2로 양쪽에서 같은 금고를 열고 KeePassXC가 직접 생성한 키 파일로 공증 CLI 조회 | 공증 CLI와 KeePassXC CLI를 사용했다. GUI 파일 선택 경로는 C14 참조 |
| 1 | C07 | 자동·시스템 잠금 | [`systemEventRevokesPendingAction`][events] 잠자기·비활성 세션·화면 잠금·종료 알림과 창 닫기에서 이전 세션·승인 취소. [공증 빌드 12 CLI](verification-results.md#공증-빌드-12의-실제-유휴-만료)로 유휴 세션 만료, 다른 금고 유지, 재인증 후에도 이전 세션 거부 확인 | 시스템이 발생시킨 실제 알림과 메뉴 막대 조작 확인 |
| 1 | C08 | 기본 마스킹·클립보드 | [`clipboardExpiresOnlyOwnedValue`][prefs] 격리 보드 두 개에서 10초 뒤 자체 값만 제거. [`clipboardOwnership`][swift] 잠금 시 제거. [`offlineVault`][swift] 검색 요약에서 비밀번호 제외. [호스팅 macOS UI](verification-results.md#호스팅-macos의-전역-빠른-검색과-otp-복사)에서 현재 OTP를 시스템 클립보드에 복사하고 자동 만료 전에 수동 잠금으로 지우는 것을 확인 | 일반 클립보드에서 종료 경합 확인 |
| 1 | C11 | 읽기 전용·권한 회수 | [`offline_session_reopen_and_secret_boundaries`][core] 읽기 전용 수정·이전 세대 거부. [확장][service]·[SSH][vaultssh] 승인 대기와 [CLI 첨부 전송][process] 중 잠금 확인 | 실제 Mac에서 Auto-Type과 교차 잠금 시험 |
| 1 | C14 | 비밀번호·키 변경 | [`killed_composite_rotation_recovers_previous_backup`][core] 교체 직전·직후 프로세스를 강제 종료하고 신·구 암호와 키 파일 네 조합, 백업 복구 확인. [공증 빌드 12 CLI](verification-results.md#공증-빌드-12의-비밀번호와-키-파일-변경)에서 거부 시 바이트 보존, 새 조합 적용, 잘못된 조합 거부와 이전 조합의 백업 복원 재확인 | 전원 차단과 GUI를 통한 과거 키 입력·복구 확인 |
| 1 | F01 | 복수 첨부 암호화 | [`offlineAttachmentRoundTripAndApproval`][feature] 복수 원본의 평문이 파일에 없고 재열기 후 내용 일치 | 각 자료의 원본 바이트열을 검사한 범위에 한정 |
| 1 | F02 | 첨부 복원·손상 거부 | [`offlineAttachmentRoundTripAndApproval`][feature] PDF·TXT·PNG·바이너리 이름·MIME·길이·내보낸 바이트 일치. [손상된 첨부 읽기 거부][codec]. [공증 빌드 12 CLI](verification-results.md#공증-빌드-12의-배포-등록과-cli-첨부-복원)에서 손상된 합성 파일의 열기·내보내기 거부와 정상 대조 파일의 첨부 복원 확인 | 실제 앱의 손상 경고 화면 확인 |
| 1 | H01 | 외부 앱 무손실 왕복 | [제품 왕복][external]에서 외부 입력과 편집 사본의 생성자·문서 지문 외 전체 모델 대조. 별도 합성 XML과 이력 보존, [`lossy_history_attribute_blocks_publication`][external] 유실 우려 시 사본 생성 거부. [공증 빌드 12 CLI와 KeePassXC 2.8.0](verification-results.md#공증-빌드-12와-keepassxc의-otp-왕복)의 두 시간 구간 실제 OTP와 외부 편집 사본 재열기 확인. [제목·UUID 참조](verification-results.md#keepassxc-참조-필드의-편집-사본-검증)의 문자열과 항목 ID를 보존했고 KeePassXC가 복사본의 새 값을 해석함 | [외부 도구 저장 시 차이](compatibility.md), 실제 GUI, 다른 외부 앱의 참조와 패스키 사용 검증 필요 |
| 1 | H06 | 독립 암호화 백업 | [Swift 프로세스 세 개](../tests/offline/Offline.swift)에서 암호화 내보내기 후 원본·이전 홈·백업을 제거하고 비밀번호, OTP, 편집 내용, 삭제 상태와 첨부 바이트 확인. [공증 빌드 12 CLI](verification-results.md#공증-빌드-12의-배포-등록과-cli-첨부-복원)로 별도 시험 홈에서 10 MiB 첨부 전체 대조. [독립 macOS 러너 복원](verification-results.md#별도-macos-러너와-os-계정에서의-백업-복원)에서 내보내기 SHA-256을 대조하고 두 번째 러너의 `nobody` 계정에서 네트워크를 차단한 프로세스로 복원 | GitHub Actions의 분리된 러너와 소스 빌드 브리지를 사용했다. 새 물리 기기의 공증 앱 검증은 A07·M10 참조 |
| 1 | H07 | 전체 항목과 첨부 내보내기 | [`encrypted_export_preserves_every_shared_and_same_name_attachment`][core]에서 동명·공유 바이트·유니코드·빈 파일 확인. [공증 빌드 12 CLI](verification-results.md#공증-빌드-12의-배포-등록과-cli-첨부-복원)로 새 시험 홈에서 항목 3건과 첨부 7건 대조. [독립 macOS 러너](verification-results.md#다른-macos-러너에서-전체-첨부-복원)에서 다른 OS 계정으로 휴지통 포함 항목 3건과 첨부 7건의 연결·이름·MIME·길이·바이트를 각각 재확인 | 새 물리 기기의 공증 앱 배포 시험은 M10 참조 |
| 1 | H10 | 쓰기 중단·공간 부족 | [64 MiB HFS+와 128 MiB APFS](../scripts/test-disk-full.sh)에서 백업·임시 쓰기·복원 공간 부족, 원본 보존과 재시도 검사. [실제 APFS 앱 시험](verification-results.md)에서 공간 부족 오류, 원본 바이트·inode와 초안 보존, 공간 확보 후 재저장·재열기 확인. [공증 빌드 7 CLI](verification-results.md)로 실제 APFS 부족 시 저장·복원 실패와 원본 보존, 공간 확보 뒤 재시도 확인. [공증 빌드 10과 11 GUI](verification-results.md#공증-빌드-11과-확장-제출-zip)에서 실제 APFS 저장 실패, 원본과 초안 보존, 공간 확보 뒤 재저장과 재열기 확인 | 물리적 전원 차단은 별도 |
| 1 | H11 | 버전 보존과 복구 | [`versioned_backups_survive_failure_retry_and_restore`][store] 실패 뒤 선택 복원. [`derived_copy_never_adopts_or_becomes_another_vaults_backup`][store] 다른 금고의 백업 경로와 겹치는 사본 차단. [공증 빌드 12](verification-results.md#공증-빌드-12와-firefox-기본-설정)에서 과거 백업의 바이트 일치, 다른 열린 금고 보존, 앱 재실행 뒤 두 금고 재열기를 확인했다. [원격 복구 XCUITest](https://github.com/jinzer0/vaulta/actions/runs/53025408986/job/164188582066)도 통과했다. | 기기 전체를 오프라인으로 전환한 상태의 복구는 A07 참조 |

## 2 · [macOS 앱 #4](https://github.com/jinzer0/vaulta/issues/4)

[앱 실행](../apps/macos/Sources/Vaulta/App.swift) 시 격리된 IPC·SSH 연결이 시작되는 것을 확인했다. 금고 조작은 [앱 모델](../apps/macos/Sources/Vaulta/Model.swift)에서 시험했다. 로컬 Xcode 27.3에서 라이트·다크와 백업 복구 시험을 확인했다. GitHub Actions의 macOS 15와 Xcode 26.3에서 라이트·다크·백업 복구 XCUITest 세 개와 확인창 선택 회귀 시험이 모두 통과했다. [로컬 실행 기록](verification-results.md) · [원격 UI 작업](https://github.com/jinzer0/vaulta/actions/runs/52989278193/job/164067476437)

| 단계 | ID | 요구사항 | 확인한 범위와 근거 | 남은 확인·제한 |
|---|---|---|---|---|
| 2 | A07 | Mac에서 오프라인 금고 사용 | [`offlineVault`][swift]와 [`twoVaultFailedSaveAndRecovery`][workspace] 두 금고 중 하나에 쓰기 충돌을 유도해 백업 복원. 다른 금고의 파일·세션·값 유지. [XCUITest][ui] 실제 창에서 생성·저장·잠금·재실행·검색. [공증 빌드 12](verification-results.md#공증-빌드-12와-firefox-기본-설정)에서 앱 프로세스 IP 송신을 차단한 채 쓰기 실패, 백업 복원, 앱 재실행과 두 금고 재열기 확인. | 기기 전체 오프라인 및 처음 평가하는 환경에서 GUI 재실행과 오류·복원 화면 확인 |
| 2 | B01 | 로그인 편집 | [`offlineVault`][swift] 사용자명 검색, 비밀번호·여러 URL·메모 재열기 일치. [`staleDraftDoesNotOverwriteNewerCredential`][swift] 오래된 초안 거부. [macOS CI](verification-results.md#기존-로그인-수정과-메모-줄바꿈) 라이트·다크에서 제목·사용자명·비밀번호·순서 있는 URL 두 개·여러 줄 메모를 수정하고 앱 재실행 뒤 대조 | 이 UI 시험은 `389cd8f`의 CI 빌드를 사용했다. 공증 빌드 12 이후의 메모 편집기 변경은 배포 검증 필요 |
| 2 | B02 | 보안 메모·일반 비밀 | [`privateRecordsAndFiltersReopen`][workspace] 원문·보호 필드와 요약 대조. [macOS UI 시험](verification-results.md#사용자-필드와-개발자-항목-및-otp의-macos-ui-검증)에서 두 종류의 본문과 보호된 사용자 필드를 생성·수정·재실행 후 대조하고 각각 가림·공개·다시 가림 및 접근성 트리의 비밀값 차단 확인 | macOS CI 빌드의 합성 항목에서 시험. 추가 VoiceOver 음성 시험은 소유자 결정에 따라 생략 |
| 2 | B08 | 중첩 그룹 이동 | [`movedEntryRespectsInheritedPoliciesAfterReopen`][workspace] 그룹 이동 후 재열어 하위 항목의 경로와 검색·자동 입력 제한 상속 확인. [호스팅 macOS 상세 UI](verification-results.md#중첩-폴더-이동과-휴지통-복원삭제)에서 실제 폴더 선택, 이동 직후 대상 목록과 사이드바, 재실행 뒤 하위 경로 확인 | 공증 후보에서 재현 |
| 2 | B09 | 태그·즐겨찾기 | [`privateRecordsAndFiltersReopen`][workspace] 태그와 즐겨찾기 추가·제거 후 재열어 필터별 ID 대조. [macOS 화면 시험](verification-results.md#분류와-생성기-재시험)에서 이름이 비슷한 태그와 즐겨찾기 결과, 변경 후 재실행, 목록 갱신 통과 | 공증 후보에서 재확인 |
| 2 | B10 | 최근 사용·정렬 | [`recentSelectionAndStableSort`][workspace] 항목 선택 직후 사용 시각과 최근 목록 갱신, 시각 동률과 사용자명 정렬 확인. [`recentSortSelectionIsIndependent`][workspace] 최근 사용의 기본 순서, 이름·사용자명 정렬과 전체 목록의 독립 설정 확인. [macOS 화면 시험](verification-results.md#분류와-생성기-재시험)에서 최근 사용 순서, 제목·사용자명 정렬과 화면별 설정 분리 통과 | 공증 후보에서 재확인 |
| 2 | B15 | 휴지통·영구 삭제 | [`trashDecisionSurvivesReopen`][workspace] 미확인 삭제 거부와 확인 후 재열기·조회 거부. [`group_inheritance_trash_and_failed_save`][core] 복원. [호스팅 macOS 상세 UI](verification-results.md#중첩-폴더-이동과-휴지통-복원삭제)에서 이동·복원, 실제 확인창 취소와 승인, 재실행 뒤 삭제 대상 부재와 비교 항목 보존 확인 | 공증 후보에서 재현 |
| 2 | B25 | 화면 모드·접근성 | [SwiftUI 접근성 시험][appkit] 밝은 모드와 어두운 모드에서 빈 화면·사이드바·보안 입력·표시 전환·잠금·저장 실패와 복원 안내 확인. [원격 XCUITest](https://github.com/jinzer0/vaulta/actions/runs/52975993455/job/164023258448) 실제 창의 라이트·다크 표시, 빠른 검색, Tab·Space 편집 열기, Escape 취소 뒤 포커스 복귀, 잠금 검증. [공증 빌드 2](verification-results.md)에서 VoiceOver를 켜고 가려진 비밀번호가 `Hidden`으로 표시되는 것을 소유자와 함께 확인했다. | 소유자 결정으로 추가 VoiceOver 음성 시험 생략. 다른 화면의 키보드 탐색은 미확인 |
| 2 | B26 | 빠른 검색 | [`pendingQueryCannotOpenPreviousMatch`][swift] 이전 결과 차단. [AppKit 접근성 동작][appkit]으로 상세 선택과 포커스 요청 확인. [공증 빌드 2](verification-results.md)에서 ⌘K, Enter와 상세 포커스 이동 확인. [호스팅 macOS UI](verification-results.md#호스팅-macos의-전역-빠른-검색과-otp-복사)에서 Finder가 활성화된 상태의 ⌃⌥Space로 Vaulta를 전면에 띄우고 포커스·검색·정확한 상세와 편집 진입 확인 | 공증 후보에서 재현 |
| 2 | E01 | 비밀번호 규칙 | [`generator_constraints_and_entropy`][codes] 길이·문자군·제외 검증. [`invalid_generator_settings_fail_closed`][codes] 불가능한 조합 거부. [macOS 화면 시험](verification-results.md#분류와-생성기-재시험)에서 제외 규칙, 불가능한 조합의 화면 안내와 적용 버튼 비활성 확인 | 공증 후보에서 재확인 |
| 2 | E02 | Diceware 문구 | [`generator_constraints_and_entropy`][codes] 단어 수·구분자·대소문자 반복 대조. [macOS 화면 시험](verification-results.md#분류와-생성기-재시험)에서 선택한 단어 수·구분자·대소문자에 맞춰 생성한 문구를 적용한 뒤 상세에서 정확한 값과 가림 상태 확인 | 공증 후보에서 재확인 |
| 2 | E04 | 사용자명·PIN | [`generator_constraints_and_entropy`][codes] 접두·접미·대문자와 숫자 전용 길이 반복 대조. [`generatorOptionsAreIndependentAcrossKinds`][feature] 종류 전환 뒤 비밀번호·사용자명·PIN의 길이, 비밀번호·사용자명의 숫자 설정, 문구·사용자명의 대소문자 설정 확인. [macOS 화면 시험](verification-results.md#분류와-생성기-재시험)에서 세 종류를 전환하며 길이·문자 설정과 적용 확인 | 공증 후보에서 재확인 |
| 2 | E05 | 생성 강도 표시 | [`entropy_follows_choice_space`][codes] 선택지에 따라 추정 엔트로피 변화. [macOS 화면 시험](verification-results.md#분류와-생성기-재시험)에서 옵션에 따라 화면의 엔트로피 표시가 달라지는 것을 확인 | 실제 생성값의 시스템 로그 노출 검사 |
| 2 | E06 | TOTP 등록 | [`desktopOTPLabels`][otpui] 제목에 비밀키가 들어가지 않음. [`desktopOTPDamagedQR`][otpui] 손상된 QR 거부. [macOS UI 시험](verification-results.md#사용자-필드와-개발자-항목-및-otp의-macos-ui-검증)에서 같은 길이의 잘못된 Base32 입력 안내 뒤 수정·등록 통과 | 실제 파일 선택창에서 손상된 QR 처리 재현 |
| 2 | E07 | 오프라인 OTP·복사 | [`desktopOTPMigrationAndReopen`][otpui] 59→60초 경계에서 새 코드 복사와 선택 변경 뒤 거부. 전용 클립보드 사용. [macOS UI 시험](verification-results.md#사용자-필드와-개발자-항목-및-otp의-macos-ui-검증)에서 카운트다운과 실제 교체 경계의 새 코드 대조. [호스팅 macOS UI](verification-results.md#호스팅-macos의-전역-빠른-검색과-otp-복사)에서 재실행 후의 현재 SHA-256 OTP를 시스템 클립보드에서 독립 계산값과 대조 | 기기 전체 오프라인과 공증 후보에서 재현 |
| 2 | E09 | OTP 설정과 변형 | [`legacy_formats`][codes] Steam·mOTP 기준값. [`desktopOTPMigrationAndReopen`][otpui] SHA 계열과 변형을 QR로 등록해 금고 재열기. [macOS UI 시험](verification-results.md#사용자-필드와-개발자-항목-및-otp의-macos-ui-검증)에서 SHA-256·31초·8자리 설정을 바꾸고 재실행 후 실제 코드와 카운트다운 대조 | Steam·mOTP의 실제 화면 확인 |
| 2 | E10 | OTP QR 내보내기·이전 | [`desktopOTPMigrationAndReopen`][otpui] Core Image와 Vision으로 합성 다중 계정 이전 QR의 PNG·JPEG 왕복. [`migration_is_all_or_nothing`][codes] 일부 오류 시 전체 거부 | Google Authenticator 실기기에서 발급한 이전 QR 대조 |
| 2 | E11 | 단독·로그인 연결 OTP | [`desktopOTPMigrationAndReopen`][otpui] 금고 재열기 후 단독 OTP와 로그인 연결 항목 대조. [`featureChecksKDBX`][feature] OTP와 복구 자료 동시 보존 | 실제 로그인 화면에서 복구 자료 접근 확인 |
| 2 | F03 | TXT·PDF 미리보기 | [앱의 미리보기 코드](../scripts/test-preview.sh)를 파일 쓰기·통신 차단 상태에서 실행해 TXT 원문과 PDF 두 페이지 대조. [공증 빌드 11 앱](verification-results.md#공증-빌드-11과-확장-제출-zip)에서 잠금 시 미리보기 닫힘과 시험 홈·임시 폴더·앱 로그에 합성 표식 없음 확인. [Spotlight와 충돌 보고서](verification-results.md#미리보기-spotlight와-충돌-보고서-확인)에서 실제 렌더러의 합성 표식 미검출 | 시스템 섬네일 캐시와 공증 앱 자체의 충돌 보고서 검증 |
| 2 | F04 | 오프라인 첨부와 한도 | [`attachmentTransferPreflight`][transfers] 로컬 파일별 10 MiB, 일괄 20 MiB 한도. [공증 CLI 12](verification-results.md#공증-빌드-12의-배포-등록과-cli-첨부-복원) 10 MiB 첨부 복원과 한도 초과 거부. [실제 WebDAV 볼륨](verification-results.md#실제-네트워크-볼륨의-첨부-다운로드-차단)에서 로컬·네트워크 파일 혼합 시 처리량 0과 본문 GET 0건 대조 | 실제 클라우드 제공자의 자리표시자 시험 |
| 2 | F05 | 끌어놓기·내보내기 | [`attachmentTransferCancellationAndSession`][transfers] 로컬 전송 중 취소와 세션 변경 시 반영 차단. [`offlineAttachmentRoundTripAndApproval`][feature] 승인 후 권한 0600 내보내기. [공증 빌드 11의 실제 저장창](verification-results.md#공증-빌드-11과-확장-제출-zip)에서 경고 취소, 지정 위치에 원본 바이트와 권한 0600 확인 | 실제 로컬 드롭·취소·재시도 확인 |
| 2 | F06 | 코드 사용·재발급 | [`loginRecoveryHistoryAndCopy`][workspace] TXT 코드 목록, 개별 사용 상태와 재발급 이력 대조 | 서비스별 입력과 붙여넣기 조작 확인 |
| 2 | F07 | 복구 키·문구 | [`loginRecoveryHistoryAndCopy`][workspace] 복구 키와 서로 다른 언어의 문구 순서·공백 유지 | 실제 단어별 공개 버튼과 가림 상태 확인 |
| 2 | F08 | 복수 복구 문서 | [`offlineAttachmentRoundTripAndApproval`][feature] 로그인과 복구 항목의 PDF·TXT 문서를 재열어 원본 바이트 대조 | 실제 드롭과 저장 창 경로로 재현 |
| 2 | F09 | 복구 자료 마스킹·복사 | [`featureChecksRecovery`][feature] 미사용 수와 재발급 상태 대조. [`loginRecoveryHistoryAndCopy`][workspace] 독립 클립보드에 개별 코드 복사 | 공개·다시 숨기기와 접근성 표시 확인 |
| 2 | G18 | API 키·토큰·DB URL | [공증 빌드 12 CLI](verification-results.md#공증-빌드-12의-개발자-항목-저장과-재열기)와 [macOS UI 시험](verification-results.md#사용자-필드와-개발자-항목-및-otp의-macos-ui-검증)에서 세 유형의 서비스·범위·만료일을 저장, 토큰 범위 수정, 재실행 후 정확한 값과 보안 편집기·가림·공개를 각각 확인 | UI 시험은 macOS CI 빌드를 사용했다 |
| 2 | M08 | 메뉴 막대와 설정 | [`persistedSettings`][prefs] 별도 프로세스로 설정 읽기. [`invalidDefaultsAndNextUnlock`][prefs] 잠금 설정 적용. [`loginApprovalAndRevocation`][prefs] 로그인 시 시작 승인 상태 모의 시험 | 실제 메뉴 막대·시스템 로그인 항목과 재로그인 확인. 일부 문구는 영어로만 제공 |

## 3 · [브라우저 #5](https://github.com/jinzer0/vaulta/issues/5)

Playwright의 Firefox 프로젝트는 폼과 페이지 함수를 실행하고 Chromium 전용 팝업·네이티브 연결·패스키 확장·기능 정책 시험을 건너뛴다. [일반 확장 시험](../apps/extension/README.md)은 모의 호스트를 쓴다. 앱과 확장 빌드 후 `npm --prefix apps/extension run e2e:service`로 [Chromium 통합 시험][service]을 실행한다. 실제 Rust 호스트와 Swift VaultService를 쓰며 [시험 코드](../apps/extension/tests/ServiceFixture.swift)가 승인한다.

| 단계 | ID | 요구사항 | 확인한 범위와 근거 | 남은 확인·제한 |
|---|---|---|---|---|
| 3 | A10 | 로컬 페어링과 채우기 | [Chromium 통합 시험][service] 확장→호스트→서비스 페어링·검색·로그인 채우기 성공. [Firefox와 공증 앱 승인창](browser-matrix.md#공증-앱의-실제-승인창)에서 앱·번들 호스트의 IP 송신을 차단하고 실제 페어링·조회·채우기 확인 | Firefox를 포함한 기기 전체 오프라인과 Chromium 계열의 실제 앱 승인창 확인 |
| 3 | D01 | 브라우저별 로그인·저장 | [서명된 설치본 시험](browser-matrix.md) Firefox·Chrome·Edge·Brave·Vivaldi의 제품 호스트에서 로그인·가입·변경·OTP·재열기 확인. [공증 빌드 7 호스트](verification-results.md)로 Chromium과 설치된 Firefox의 서비스 시험 재통과. [공증 빌드 10의 AppKit 승인창](browser-matrix.md#공증-앱의-실제-승인창)에서 Firefox 로그인·가입 저장·재열기 확인. [공증 빌드 12](verification-results.md#공증-빌드-12와-firefox-기본-설정)에서 Firefox와 Chrome 실제 툴바의 페어링·채우기 승인과 거부·닫기 취소 통과 | 스토어 배포와 나머지 브라우저의 실제 앱 승인창 확인 |
| 3 | D03 | Native Messaging 인증 | [`browser_approval_and_revocation`][native] 미페어링·해제·이전 토큰 거부. [Chromium 통합 시험][service] 재시작 후 이전 승인 거부와 재페어링. [공증 빌드 7 호스트](verification-results.md)로 받아 둔 정상 응답을 잠금·재인증 후 돌려줘도 입력되지 않음. [공증 빌드 10과 Firefox](browser-matrix.md#공증-앱의-실제-승인창)에서 실제 채우기 거부, 앱 잠금과 재페어링 확인 | 최종 스토어 설치본의 연결·승인·해제 확인 |
| 3 | D04 | 여러 계정 제안 | [inline chooser uses trusted keyboard selection][forms] 검색 후 두 번째 계정 선택 | [공증 빌드 10과 정식 Chrome](browser-matrix.md#공증-앱의-실제-승인창)에서 동명 계정의 선택값 확인. 스토어 설치본 재시험 필요 |
| 3 | D05 | 다단계 로그인 | [폼 시험][forms] 사용자명·비밀번호 분리 입력. [빌드 12 호스트와 정식 Chrome](verification-results.md#공증-빌드-12와-firefox-기본-설정)에서 두 페이지의 계정 유지, 선택 110.3초 유지와 121.2초 만료 확인. [확장 백그라운드 시험][policy] 시험 시계에서 119,999 ms까지 선택 유지, 120,000 ms에 선택만 만료. [Firefox와 빌드 12 서명 호스트](verification-results.md#공증-빌드-12의-브라우저-대상-변경과-cli-금고-선택)에서 두 페이지로 계정 선택 유지, 필드별 승인, 실제 2분 뒤 선택 만료 확인 | 스토어 서명 설치본과 다른 Chromium 계열 브라우저에서 재확인 |
| 3 | D06 | 신규 저장·변경 승인 | [팝업][popup]을 열면 신규·변경 폼을 감지해 저장이나 업데이트 제안. 입력 변경 시 중단. [서비스 시험][service] 확인 후 재열기 대조. [공증 빌드 11과 Chrome](browser-matrix.md#공증-앱의-실제-승인창)에서 실제 승인 대기 중 팝업 종료 및 신규·변경 거부 시 원본 보존, 승인 후 저장 확인 | 사이트 제출 완료 여부는 감지하지 않음. 비밀번호가 그대로인 일반 로그인도 사용자명이 일치하면 업데이트를 제안할 수 있음 |
| 3 | D07 | 생성값 삽입·저장 | [Chromium 통합 시험][service] 가입·변경 양쪽에서 생성값을 삽입하고 승인 후 별도 프로세스가 금고를 다시 열어 채운 값 대조. [공증 빌드 10과 Firefox](browser-matrix.md#공증-앱의-실제-승인창)에서 가입 생성·실제 저장 거부와 승인·금고 재열기 뒤 값 대조. 공증 빌드 11과 정식 Chrome의 실제 툴바 팝업·승인창으로 가입과 변경의 생성값을 재열기 후 대조 | 스토어 서명 설치본에서 최종 확인 |
| 3 | D08 | 카드·신원·주소 | [Chromium 통합 시험][service] 제품 KDBX의 카드·신원·주소 항목 중 선택한 필드만 요청하고 다른 입력값 유지. [Firefox와 빌드 12 서명 호스트](browser-matrix.md#공증-앱의-실제-승인창)에서 선택 필드의 입력과 중복 대상 거부 확인 | Firefox 실제 툴바·앱 승인창과 스토어 설치본으로 재시험 |
| 3 | D09 | 사용자 필드 연결 | [Chromium 통합 시험][service] autocomplete·ID·이름으로 지정한 입력에만 채우고 중복 이름 거부. [Firefox와 빌드 12 서명 호스트](verification-results.md#공증-빌드-12의-브라우저-대상-변경과-cli-금고-선택)에서 세 필드를 동시에 매핑해 승인 범위 확인. 여러 폼·중복 대상 또는 승인 중 대상 요소가 교체되면 입력 거부 | 작업별 매핑 방식. 실제 서비스와 스토어 서명본에서 확인 |
| 3 | D10 | HTTP Basic 인증 | [native messaging handshake][basic] 시험 호스트로 루프백 HTTPS 인증. [Basic Auth 검사][policy] 포트·탭·출처 불일치 거부. [정식 Chrome과 빌드 12 서명 호스트](verification-results.md#공증-빌드-12-호스트의-http-basic-인증)에서 승인·거부·취소·만료와 브라우저 캐시 확인. [Firefox 제출본](verification-results.md#firefox-기본-포트-수정과-확장-제출본)에서 실제 기본 포트 실패 재현 후 승인 통과 | 실제 툴바의 브라우저 권한 조작과 AppKit 승인창, 최종 스토어 서명본 검증 |
| 3 | D11 | 사이트 규칙 | [matching rules narrow trusted origins][policy] 도메인·호스트·정확한 URL·정규식의 일치와 불일치 대조. [Firefox와 공증 호스트 시험](verification-results.md#firefox-사이트-권한과-공증-빌드-12의-잠금-처리)에서 정확한 URL을 적용한 뒤 같은 출처에서 다른 경로로 이동하면 제안이 숨고 검색·폼 검사·쓰기 요청이 없음을 확인 | 실제 툴바와 스토어 설치본에서 재확인 |
| 3 | D12 | 사이트별 채우기·저장 | [Chromium 재시작 시험][popup] 사이트별 채우기·저장 권한 유지와 채우기 차단 시 네이티브 검색 0건. [Firefox와 공증 호스트 시험](verification-results.md#firefox-사이트-권한과-공증-빌드-12의-잠금-처리)에서 팝업을 다시 열어 채우기만 차단한 상태에서 승인 저장, 저장만 차단한 상태에서 선택 채우기 확인. 같은 Firefox 시험 프로필의 재시작 두 번 뒤 두 설정과 연결된 검색·폼 검사 차단을 다시 확인 | 스토어 서명본 설정 UI 확인 |
| 3 | D13 | 위험한 대상 거부 | [폼 시험][forms]과 [호스트 시험][native]에서 숨김·프레임·HTTP·유사 출처 거부. [Chromium 통합 시험][service] 승인 대기 중 탭 전환·다른 출처 이동 시 입력 중단. [패스키 회귀 시험](../apps/extension/tests/policy.test.ts)에서는 준비 응답 중 탭을 바꾸면 호스트로 보내지 않는지 확인. [Firefox와 빌드 12 서명 호스트](verification-results.md#공증-빌드-12의-브라우저-대상-변경과-cli-금고-선택)에서 다른 HTTPS 포트 이동이나 탭 전환 뒤 이전 요청의 입력 차단 확인. HTTP, 숨은 입력, 다른 출처의 iframe에서도 값이 입력되지 않음 | 스토어 서명 설치본에서 재확인 |
| 3 | D14 | 키보드·메뉴·단축키 | [실제 확장 팝업][actionsweb] 등록된 단축키 확인 후 브라우저 동작 호출, 키보드로 두 번째 계정 선택·채우기. 문맥 메뉴 처리기의 잘못된 대상 거부 | 브라우저별 실제 키 조합 입력과 OS 문맥 메뉴 선택 확인 |
| 3 | D15 | 선택 제출·브라우저 자체 저장 | [Chromium 팝업 시험][popup] 사용자가 허용한 POST만 제출하고 재시작 시 동의 초기화. [서비스 시험][service] 임시 프로필의 자체 저장 해제 유지. [Firefox와 공증 빌드 12 호스트](verification-results.md#firefox의-명시적-https-제출)에서 명시적 HTTPS POST 한 번, GET·대상 변경 후 미제출과 재시작 뒤 동의 초기화 확인 | 브라우저 자체 저장 대화상자와 충돌 확인 |
| 3 | D16 | 연결 상태·이력·비공개 모드 | [팝업 시험][popup] 창별 비공개 승인 격리, 일반 창 전환 후 이력 차단, Chromium 재시작 시 이력·페어링 제거. [백그라운드 시험](../apps/extension/tests/policy.test.ts) 비공개 창의 로그인 저장·패스키 등록 거부, 승인한 창의 채우기와 일반 창의 저장 허용. [호스트 시험][native] 해제 후 요청 거부. [Firefox 실측](browser-matrix.md#비공개-창)에서 실제 비공개 창 두 개의 개별 허용, 합성 채우기, 창별 설정 삭제와 연결 해제 확인. [정식 Chrome과 빌드 12 서명 호스트](browser-matrix.md#비공개-창)에서 실제 시크릿 창별 승인, 창 종료 시 정리, 공유 토큰 폐기, 대기 중 채우기 취소 확인 | 나머지 대상 브라우저와 스토어 서명 설치본에서 재확인 |
| 3 | D19 | 패스키 등록·로그인·삭제 | [협력 페이지와 SimpleWebAuthn 검증][rp] ES256·EdDSA 등록과 로그인, 잘못된 RP·영구 삭제 후 인증 거부 | [협력 규약](../apps/extension/tests/passkeys.md) 전용. 일반 사이트의 WebAuthn 호출 연동 미지원 |
| 3 | D20 | 패스키 암호화 백업 | [브라우저와 서버 검증][rp] 암호화된 내보내기 파일을 새 프로세스로 열어 같은 RP에 로그인하고 PRF 결과 대조 | 새 Mac에서 외부 RP와 재현 |
| 3 | D22 | WebAuthn PRF·알고리즘 | [`webauthn_prf_known_answers`][passkeys] 기준값 대조. [로컬 RP][rp] 미지원 알고리즘과 지원 순서 협상 및 복원 후 PRF 검증 | 외부 상호 운용 시험과 추가 표준 벡터 확인. 필수 사용자 검증 요청은 거부 |
| 3 | E08 | 분할 OTP와 만료 | [OTP single, split and stale][forms] 한 칸·여섯 칸 입력과 만료 거부. [공증 빌드 12와 정식 Chrome](verification-results.md#공증-빌드-12와-firefox-기본-설정)의 승인 만료·팝업 닫기·출처 전환 확인. [확장 커밋 `970ff15`](verification-results.md#분할-otp-수정과-확장-제출본)에서 쓰기 도중 만료 후 값 복원과 만료 자동 제출 차단을 Chromium·Firefox 회귀 시험으로 확인. [빌드 12와 최신 Chrome 제출 ZIP](verification-results.md#공증-빌드-12의-브라우저-대상-변경과-cli-금고-선택)에서 실제 만료 뒤 미입력, 새 승인 뒤 여섯 칸 입력과 기준값 일치 재확인 | 다른 브라우저와 스토어 설치본에서 앱 연동 재시험 |

## 4 · [개발자 도구 #6](https://github.com/jinzer0/vaulta/issues/6)

SSH 시험은 실제 OpenSSH·Git과 시험용 승인 백엔드를 사용한다. CLI 시험은 별도 프로세스에서 앱 서비스에 연결하고 시험 코드가 승인을 처리한다. 브라우저·SSH·CLI·Auto-Type 모두 실제 앱에서 승인 대기와 실행 중 각각 잠근 뒤 재인증해도 이전 작업이 재개되지 않는지 확인해야 한다.

| 단계 | ID | 요구사항 | 확인한 범위와 근거 | 남은 확인·제한 |
|---|---|---|---|---|
| 4 | B05 | SSH 전용 항목 | [`importMoveAndReopen`][sshui] 화면 밖에서 OpenSSH 키를 가져와 그룹 이동·저장·잠금·재열기 후 개인키 가림 확인 | 파일 선택을 주입하고 초안에서 그룹을 지정. 실제 선택과 드래그 미검증 |
| 4 | B27 | 치환·URL·명령 승인 | [`resolvedActionsRequireOneApprovalEach`][actions] 실제 로컬 명령을 승인 후 한 번만 실행. 취소·재사용·재열기 후 거부. URL은 시험용 열기 함수로 대조 | 실제 승인 창과 브라우저 열기 확인 |
| 4 | D17 | 전역·항목별 Auto-Type | [`autoTypeStopsOnFocusLossAndVaultLock`][actions] 기록용 대상에서 전역·사용자 지정 입력 도중 포커스 변경과 금고 잠금 시 중단 확인. [실기기 기록](verification-results.md)에서 활성 수신 앱으로 전역·항목별 전송, 승인 취소, 로컬 서명 수정본의 포커스 이탈 시 중단을 확인했다. 공증 빌드 3의 직접 승인에서 비활성 앱을 다시 활성화해 지정 창에만 입력했다. 공증 빌드 10의 [실제 화면 잠금 재시험](verification-results.md)에서 A는 비어 있고 B에는 잠금 전에만 합성 입력 19자가 전달됐다. 공증 CLI로 금고 잠금을 확인한 뒤 같은 합성 금고를 다시 열고 B에 초점이 유지된 33.745초 동안 재개되지 않았다. 대조 실행은 1,200자와 26.738초였다. | — |
| 4 | G01 | OpenSSH 가져오기 | [`encrypted_openssh_import`][ssh] 암호 오류 거부. [`importMoveAndReopen`][sshui] 원본 제거 후 공개키 복사값과 표시 지문 대조 | 전용 클립보드와 시험용 파일 선택 사용 |
| 4 | G02 | SSH 키 생성 | [`openssh_keys_and_git`][ssh] Ed25519·RSA·ECDSA의 공개키·지문·서명을 OpenSSH로 검증. [공증 CLI와 격리 Release 서비스](verification-results.md#공증-빌드-12의-git-서명과-ssh-인증서)의 세 키로 기본 Apple OpenSSH 지문과 서명 승인·거부 대조 | 배포 대상의 다른 macOS 버전에서 확인 |
| 4 | G03 | 키 열거·서명 통제 | [`vault_signing_and_lock`][vaultssh] 제품 서비스와 ssh-add로 키 목록·승인 대기 중 잠금 확인. [실제 서명 전달 시험](../crates/vault-ffi/src/tests.rs)에서 서명을 만든 뒤 소켓 전송 전에 잠금·재인증하면 이전 서명을 거부하고 새 승인으로 서명. [공증 빌드 12](verification-results.md#공증-빌드-12와-firefox-기본-설정)의 실제 승인창과 메뉴에서 잠금 중 서명 거부, 재인증 후 새 승인으로 OpenSSH 서명 확인 | 실제 앱의 승인 대기·전달 중 잠금 경합 확인 |
| 4 | G04 | Git 인증·커밋 서명 | [`vault_git_remote`][vaultssh] 커밋 서명·검증, 루프백 원격 HEAD 대조. [공증 빌드 12 CLI와 Release 서비스](verification-results.md#공증-빌드-12의-git-서명과-ssh-인증서)에서 거부·잠금 중 커밋 미생성, 공개키 인증 실패, 재인증 뒤 새 승인으로 서명과 원격 HEAD 대조 | 승인 API를 시험 프로세스가 호출함. 실제 데스크톱 창 확인 |
| 4 | G05 | 승인 범위와 만료 | [`approval_scope`][scope] 소켓 연결·세대·만료·취소에 따라 재승인. [공증 빌드 12](verification-results.md#공증-빌드-12와-firefox-기본-설정)의 실제 승인창에서 다른 OpenSSH 연결의 재승인, 288초 재사용·5분 경과 후 만료, 잠금과 재인증 후 재승인을 확인 | 연결 단위 승인. 앱 단위 신원 확인 범위는 미검증 |
| 4 | G06 | SSH 인증서 | [`vault_certificate_after_reopen`][vaultssh] 인증서 재열기·만료 후 원격 인증 거부. [`importMoveAndReopen`][sshui] 유효 기간과 상태 표시. [빌드 12의 루프백 Git 시험](verification-results.md#공증-빌드-12의-git-서명과-ssh-인증서)에서 인증을 시작한 뒤 대기 승인 중 만료된 인증서의 서명 거부와 새 인증서로 재인증 확인 | 실제 앱 승인창과 다른 macOS 버전에서 확인 |
| 4 | G07 | 연결 설정·복구 | [`connector_scopes_socket_and_reports_failure`][ssh] 자식에만 적용. [등록 취소·기존 설정 보존·무응답 SSH 중단][connectors]. [빌드 12 배포 ZIP과 소스 ZIP](verification-results.md#공증-빌드-12의-배포-등록과-cli-첨부-복원)에서 새 홈의 다섯 등록 경로와 Brave 공유 소유권을 검사했다. Chrome·Firefox 등록 프로세스를 게시 직전·직후 또는 기존 등록 확인 중 종료한 뒤 재시도와 외부 등록 보존을 확인했다. 등록 파일 삭제 전·후에 해제 프로세스를 중단한 시험에서도 반복 해제가 성공했고 다른 브라우저의 등록이 유지됐다. | 실제 사용자 설정, 전원 단절 중 등록·해제 미확인 |
| 4 | G13 | CLI 항목·첨부·OTP | [`approved_workflow`][cli] 조회·검색·편집·삭제·그룹·첨부·OTP·생성. [`lock_during_attachment_stream_stops_subsequent_chunks`][process] 잠금 후 전송 중단. [공증 빌드 12 CLI와 격리된 Release 서비스](verification-results.md#firefox-사이트-권한과-공증-빌드-12의-잠금-처리)에서 2 MiB 출력 도중 잠금·재인증 후 이전 프로세스의 중단과 새 승인으로 보낸 원본 바이트 일치를 세 번 확인했다. | 실제 앱 메뉴를 통한 출력 중 잠금 경합 확인 |
| 4 | G14 | CLI 생성·잠금·재인증 | [`interactive_terminal`][cli] 실제 가상 터미널에서 암호 표시 차단, Ctrl+C·D와 SIGINT·SIGTERM·SIGHUP 후 터미널 복구, 잠금·재인증 시 이전 요청 거부. [공증 빌드 7의 실제 가상 터미널](verification-results.md)에서 단말 상태 복구, 재인증과 이전 선택 거부도 확인. [공증 빌드 11 CLI와 격리 서비스](verification-results.md#공증-빌드-11과-확장-제출-zip)에서 실제 가상 터미널 18개 판정 통과. [공증 빌드 12의 실제 승인창](verification-results.md#공증-빌드-12와-firefox-기본-설정)에서 생성·재인증, 메뉴에서 전체 잠금 후 대기 조회 취소, 이전 핸들 거부와 새 승인 재검증 | — |
| 4 | G15 | CLI 데이터 작업 | [`approved_workflow`][cli] 내보내기·병합·가져오기·분석·복원 결과, 실패 시 종료 코드와 빈 출력 확인. [공증 빌드 4](verification-results.md)에서 두 합성 금고의 병합 충돌과 다른 금고의 백업 거부, 복원·가져오기 뒤 항목과 첨부 전수 비교. [공증 빌드 12 CLI](verification-results.md#공증-빌드-12의-cli-병합과-복원)로 충돌 거부, 원본 ID 병합, 새 ID 가져오기, 분석 집계와 암호화 백업 복원 재확인 | — |
| 4 | G16 | 허용 필드만 전달 | [`interactive_terminal`][cli] `/bin/cat`에 파이프로 전달한 JSON·템플릿 바이트 대조. [`rejects_unauthorized_template_and_private_key_before_ipc`][args] 권한 밖 요청 거부. [공증 빌드 12 CLI](verification-results.md#공증-빌드-12의-cli-필드-공개-범위-검증)에서 기본·명시 필드와 승인 범위 대조, 비밀번호 거부 시 빈 출력, 별도 승인 후 비밀번호만 전달 | 파이프 이후의 수신 프로그램과 전달된 값은 호출자가 관리 |
| 4 | M09 | CLI 설정·진단 | [`flag_environment_and_config_precedence`][process] 옵션·환경·설정 우선순위. [`diagnostics_are_redacted_and_app_is_required`][process] 실패 출력 점검. [공증 빌드 7](verification-results.md)에서 틀린 비밀번호, 승인·읽기 전용 거부, 잘못된 입력·설정, 연결 불가와 출력 파이프 오류를 재현했다. CLI와 시험 서비스 출력 및 수집한 통합 로그에 합성 비밀값이 없었다. 조회한 12개 CLI PID의 로그 이벤트는 0건이었고 시험 서비스의 공개 표식은 수집됐다. 잠금 해제 승인 대기 중 `SIGABRT`로 생성된 시험 CLI 보고서에 합성 비밀번호가 없었다. [공증 빌드 12 CLI](verification-results.md#공증-빌드-12의-브라우저-대상-변경과-cli-금고-선택)에서 실행 중인 금고 두 개로 세 선택 경로를 대조했다. 잠금·재열기 뒤 이전 핸들은 종료 코드 3과 빈 표준 출력으로 거부되고 새 선택으로 조회됐다. [빌드 12 실패 진단](verification-results.md#공증-빌드-12-cli-실패-진단)에서 종료 코드 2–7, 공개 대조 표식이 수집된 통합 로그와 시험 CLI 충돌 보고서를 대조했다. | 별도 실패 경로와 GUI 충돌 보고서 검사 |

[release]: ../tests/test_release.py
[core]: ../crates/vault-core/tests/engine.rs
[external]: ../crates/vault-core/tests/external.rs
[kdbx]: ../crates/vault-kdbx/src/tests.rs
[codec]: ../crates/vault-kdbx/tests/storage.rs
[store]: ../crates/vault-store/src/tests.rs
[desktop]: ../apps/macos/Tests/VaultaTests/DesktopTests.swift
[swift]: ../apps/macos/Tests/VaultaTests/IntegrationTests.swift
[feature]: ../apps/macos/Tests/VaultaTests/Features/FeatureTests.swift
[ui]: ../tests/macos-ui/VaultaUITests.swift
[codes]: ../crates/vault-codes/tests/codes.rs
[native]: ../crates/native-host/tests/browser.rs
[policy]: ../apps/extension/tests/policy.test.ts
[forms]: ../apps/extension/tests/forms.spec.ts
[popup]: ../apps/extension/tests/extension.spec.ts
[basic]: ../apps/extension/tests/native.spec.ts
[passkeys]: ../crates/vault-passkeys/tests/ceremony.rs
[ssh]: ../crates/ssh-agent/tests/interop.rs
[scope]: ../crates/ssh-agent/src/socket.rs
[cli]: ../crates/vault-cli/tests/workflow.rs
[process]: ../crates/vault-cli/tests/process.rs
[args]: ../crates/vault-cli/src/tests.rs
[matrix]: ../experiments/kdbx/src/main.rs
[service]: ../apps/extension/tests/service.spec.ts
[sshui]: ../apps/macos/Tests/VaultaTests/Features/SSHKeyUITests.swift
[events]: ../apps/macos/Tests/VaultaTests/SystemEventsTests.swift
[otpui]: ../apps/macos/Tests/VaultaTests/Features/AuthenticatorTests.swift
[actionsweb]: ../apps/extension/tests/browser-actions.spec.ts
[appkit]: ../apps/macos/Tests/VaultaTests/WorkspaceUITests.swift
[copytest]: ../apps/macos/Tests/VaultaTests/EditableCopyTests.swift
[prefs]: ../apps/macos/Tests/VaultaTests/PreferencesTests.swift
[transfers]: ../apps/macos/Tests/VaultaTests/Features/AttachmentTransferTests.swift
[actions]: ../apps/macos/Tests/VaultaTests/Features/ActionTests.swift
[rp]: ../apps/extension/tests/passkeys-service.ts
[connectors]: ../tests/test_connectors.py
[vaultssh]: ../crates/vault-cli/tests/ssh.rs
[workspace]: ../apps/macos/Tests/VaultaTests/WorkspaceTests.swift
