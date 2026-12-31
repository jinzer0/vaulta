# 실험판 빌드와 공개 전 점검

## 지원 대상과 재현 환경

실험판의 첫 대상은 macOS 14 이상 Apple Silicon이다. 직접 배포를 가정하며 Intel, App Store, 자동 업데이트는 검증하지 않았다. 로컬 실행 환경은 macOS 27.0 (26A425) arm64, Apple Swift 6.4.4, Rust/Cargo 1.101.0, Node 24.24.0과 npm 12.2.3이다. 빌드에는 네트워크로 의존성을 미리 준비하며 앱은 계정이나 서버 연결을 요구하지 않는다.

```sh
rustup toolchain install 1.101.0 --profile minimal --component rustfmt,clippy
export RUSTUP_TOOLCHAIN=1.101.0
scripts/build-app.sh
open dist/Vaulta.app
```

빌드는 UniFFI 바인딩을 다시 만들고 앱과 도구를 임시 서명한다. 새 금고에 합성 로그인 하나를 넣고 잠근 뒤 종료한다. 재실행 후 파일을 열어 검색·표시·복사한 다음 다시 잠근다. 설정에서 자동 잠금, 클립보드 만료, 테마와 언어를 확인한다. 주 화면 외 일부 문구는 영어로 표시된다. 전역 검색 기본값은 ⌃⌥Space다.

최적화한 후보가 필요하면 `scripts/build-app.sh --candidate`를 실행한다. Swift와 Rust의 release 구성을 함께 사용하고 도구를 포함한 별도 번들을 `dist/candidate/Vaulta.app`에 만든다. 이 후보도 임시 서명 상태다. 외부 배포 전에 Developer ID 서명과 공증, 변조 거부 검사가 필요하다.

## 저장과 복원

- [지원 형식](compatibility.md)을 먼저 확인한다. 새 금고와 암호화 백업은 직접 관리하고 비밀번호와 선택적 키 파일을 각각 안전한 별도 위치에 보관한다. 유일한 복구 수단을 같은 금고에 두면 잠금 해제에 사용할 수 없다.
- 호환되는 외부 4.x 금고에서 금고 관리 → **편집용 사본 만들기**를 선택하고 새 파일을 지정한다. 사본을 열 때도 원래 비밀번호와 키 파일이 필요하다. 원본과 사본은 자동으로 동기화되지 않는다. 직접 읽기 전용을 선택했거나 문서를 보존할 수 없으면 이 기능을 사용할 수 없다.
- 첨부파일은 로컬 파일만 받는다. 한 파일은 최대 10 MiB, 한 번에 최대 20 MiB까지 선택하거나 드롭할 수 있다. 대기열에서 진행 상태를 보고 취소하거나 다시 시도한다. 항목을 저장해야 금고에 반영된다.
- 저장 전 기존 암호화본을 금고 옆의 `.<파일 이름>.vaulta-backups/`에 보관한다. 같은 볼륨에서 새 파일을 작성하고 다시 열어 비교한 뒤 교체한다. 정상 저장 이후 최신 10개를 유지한다. 강제 종료 시 임시 암호화본이 남을 수 있다.
- 오류가 나면 반복해서 덮어쓰지 말고 원본과 백업을 각각 별도 경로에 복사한다. 기존 백업이 남은 이름을 다시 사용하려면 새 금고나 사본을 다른 이름 또는 경로에 저장한다. 외부 변경이 있으면 다시 연다. 앱의 금고 관리 → 백업 및 복원에서 원하는 버전을 선택한다. 키 변경 전 파일은 당시의 비밀번호와 키 파일로 직접 열어야 한다.
- 독립 복원 시험은 [CLI](../crates/vault-cli/README.md)에서 `vaulta export copy.kdbx`로 암호화본을 만들어 새 환경에서 파일과 자격증명만으로 연다. 항목, 참조와 첨부 바이트를 대조한다. 평문 첨부 내보내기는 별도 승인이 필요하다.

## 연결과 제거

1. `npm ci --prefix apps/extension`과 `npm --prefix apps/extension run build`를 실행한다. 별도 시험 프로필에서 `apps/extension/.output/chrome-mv3` 또는 `firefox-mv3/manifest.json`을 개발용으로 로드한다.
2. 앱 번들을 이동하지 않은 상태에서 `scripts/install-native.sh chromium install`을 실행한다. 브라우저 이름은 chrome, chromium, edge, brave, vivaldi, firefox 중 하나다. macOS의 Brave는 Chrome과 호스트 등록을 공유하므로 `scripts/install-native.sh brave install --share-with-chrome`을 사용한다. `status`와 `remove`에도 같은 옵션을 지정한다. `status`로 등록 상태를 확인한다. 금고 하나만 열고 확장과 앱에서 페어링을 승인한다. 사이트와 요청한 필드를 확인한다. 테스트에 사용자 계정이나 실제 웹 자격증명을 사용하지 않는다.
3. 해제할 때 확장에서 연결을 끊고 앱에서 연결 승인을 취소한 뒤 같은 브라우저 이름으로 `scripts/install-native.sh chromium remove`를 실행한다. 사용자 프로필에서 시험용 확장을 제거한다. 기존 매니페스트가 다른 경우 스크립트는 변경을 거부한다. 공유 등록을 삭제하면 다른 브라우저도 영향을 받는다. Brave 명령은 기존 Chrome 등록을 지우지 않는다. 옵션 없는 `brave remove`는 구버전의 Brave 전용 경로만 정리한다.
4. CLI는 앱의 `Contents/Helpers/vaulta`에서 실행한다. 브라우저 등록과 SSH 환경 도구에는 Python 3이 필요하다. SSH는 `crates/ssh-agent/bin/vaulta-ssh-env --status`로 확인하고 `--` 뒤에 시험 명령을 넣어 해당 자식 프로세스에만 적용한다. 셸 설정은 변경하지 않는다.
5. 삭제 전 로그인 시 시작을 해제하고 연결을 제거한다. 앱을 잠그고 종료한 뒤 번들을 제거한다. 금고와 백업은 자동 삭제되지 않는다. `~/.vaulta`의 설정과 IPC 파일, 내보낸 사본과 클립보드를 별도로 확인한다.

공증 ZIP으로 배포한 앱을 연결할 때는 해당 버전의 소스 ZIP에서 등록 스크립트를 사용한다. 설치한 Vaulta 번들의 절대 경로를 지정하고 등록 확인과 제거에도 같은 호스트 경로를 사용한다. 아래 명령은 Vaulta를 `/Applications`에 둔 Firefox 예다. Brave를 쓰면 브라우저 이름을 `brave`로 바꾸고 세 명령에 각각 `--share-with-chrome`을 붙인다.

```sh
export VAULTA_NATIVE_HOST="/Applications/Vaulta.app/Contents/Helpers/native-host"
scripts/install-native.sh firefox install
scripts/install-native.sh firefox status
# 연결 해제 후 실행
scripts/install-native.sh firefox remove
```

호스트 경로를 생략하면 스크립트는 소스 트리의 `dist/Vaulta.app`에서 개발용 호스트를 찾는다. `status`는 매니페스트와 실행 파일 존재를 검사한다. 브라우저에서 페어링과 승인 요청을 확인하는 절차는 [브라우저 검증](browser-matrix.md)에 있다.

## 자동 검증

```sh
cargo install cargo-audit --version 0.23.0 --locked
npm ci --prefix apps/extension
(cd apps/extension && npx playwright install chromium firefox)
python3 -m venv .tools/ssh-python
.tools/ssh-python/bin/python -m pip install asyncssh==2.21.1
VAULTA_FETCH_KDBX_CORPUS=1 \
VAULTA_TEST_DISK_FULL=1 VAULTA_TEST_PYTHON="$PWD/.tools/ssh-python/bin/python" \
KEEPASSXC_CLI=/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli \
MACPASS_APP=/Applications/MacPass.app scripts/verify.sh
```

각 환경 변수를 생략하면 해당 외부 비교, 합성 파일, Git 원격 또는 공간 부족 시험은 제외된다. `VAULTA_FETCH_KDBX_CORPUS=1`은 [체크섬을 고정한 시험 자료](../tests/codec-fixtures.sha256)를 임시 경로에 받는다. 같은 파일 트리가 있다면 `VAULTA_TEST_KDBX_CORPUS`에 그 루트를 지정한다. [오프라인 시험](../scripts/test-offline.sh)은 Swift 프로세스 세 개에만 macOS의 네트워크 차단을 적용한다. 앱의 전체 GUI나 시스템 전체 네트워크 설정은 바꾸지 않는다.

브라우저 시험은 [확장 시험 안내](../apps/extension/README.md)를 참고한다. Chromium에서 실제 호스트와 Swift 서비스까지 연결하는 `e2e:service`는 승인 응답을 합성 시험 코드가 처리한다. [브라우저별 설치본 시험](browser-matrix.md)은 별도로 실행한다. 정식 Chrome의 개발용 확장 설치와 Brave의 공유 등록은 일회용 홈에서만 시험했다.

[XCUITest](../tests/macos-ui/README.md)는 로그인된 시험 데스크톱에서 전체 Xcode와 XcodeGen을 준비하고 ABC 또는 U.S. 입력 소스로 `scripts/ui-test.sh`를 실행한다. [CI 워크플로](../.github/workflows/verify.yml)는 GitHub의 Apple Silicon `macos-15` 이미지에서 Python 3.13과 Xcode 26.3을 사용한다. 전체 검증과 UI 시험은 독립된 작업이다. Xcode 27.3과 XcodeGen 2.49.1로 이 Mac에서 실행한 시험은 [검증 결과](verification-results.md)에 기록한다. [GitHub Actions 실행](https://github.com/jinzer0/vaulta/actions/runs/52970614714)

## 무료 기능과 고지

M1의 로컬 금고, OTP, 생성기, 문서·첨부, 개발자 도구 및 확장에는 결제나 서버 계정이 필요 없다. 소유자는 Vaulta 자체 개발분에 Apache-2.0을 선택했다. 외부 코드와 데이터에는 각 원본의 라이선스가 적용된다. 실험용 비교기와 외부 클라이언트는 제품 배포 대상에서 제외한다.

`python3 scripts/licenses.py > dist/dependencies.md`는 앱 Rust 라이브러리, 호스트, CLI의 대상별 의존성과 확장 잠금 파일의 런타임·빌드 의존성을 나열한다. 새 라이선스 표현은 검토 전 실패한다. `scripts/build-app.sh`는 앱에, `scripts/verify.sh`는 확장 두 종류에도 `Third-Party-Notices.txt`를 넣는다. 라이선스 원문이 빠진 크레이트는 [동일 커밋의 상위 저장소 파일](../packaging/licenses/README.md)을 사용한다. 앱에는 [EFF 단어 목록 고지](../crates/vault-codes/NOTICE.md)도 포함한다. 앱과 두 확장 모두 저장소의 [Apache 2.0 원문](../LICENSE)을 빌드에 포함한다.

제품별 최종 검토에서는 실제 번들과 빌드용 의존성의 차이, 생성 코드, 패키지별 저작권·고지문, [MPL 대상 소스의 제공 방법](https://www.mozilla.org/en-US/MPL/2.0/FAQ/), Unicode 및 도메인 데이터 조건을 확인한다. 목록 생성만으로 재배포 검토를 완료할 수 없다.

후보를 만든 커밋과 같은 의존성·Rust 도구 체인으로 최종 ZIP의 고지를 대조한다. 확장 ZIP은 Chrome과 Firefox에 각각 실행한다.

```sh
python3 scripts/notices.py macos --check-zip /path/to/Vaulta-arm64.zip
python3 scripts/notices.py extension --check-zip /path/to/Vaulta-chrome.zip
python3 scripts/notices.py extension --check-zip /path/to/Vaulta-firefox.zip
```

검사는 ZIP을 풀지 않고 Apache 원문과 생성한 제3자 고지의 바이트를 확인한다. macOS ZIP의 EFF 및 Rust 표준 라이브러리 고지도 확인한다. 배포 서명 검사는 아래 절차를 따른다.

공증 빌드 12에 대응하는 소스 ZIP에는 고정 커밋의 소스, UniFFI가 생성한 파일과 해시, 바인딩 재생성 명령이 들어 있다. 배포 파일과 소스를 연결할 때는 [빌드 12와 소스 ZIP 해시](verification-results.md#공증-빌드-12와-확장-제출본의-재배포-고지) 및 [최신 확장 제출본 해시](verification-results.md#firefox-기본-포트-수정과-확장-제출본)를 사용한다.

## 공개를 막는 조건

[Phase 0–5 소유자 승인](milestone-1.md)과 별도로 다음 조건을 모두 충족하고 출시 승인을 받아야 한다.

- [83개 요구사항](validation.md)과 [보안 설계](security-design.md)의 검증 결과, 원격 CI 실행 결과, 독립 보안 검토와 발견 사항 수정·재시험 기록, 합성 데이터 사용자 베타 증거가 필요하다. 배포물별 재배포 조건과 고지 검토를 마친다. 단계별 이슈에는 비밀정보를 제외한 커밋·환경·예상값·실측값·제한만 남긴다.
- [실기기 시험지](device-checks.md)에 따라 네트워크 차단, 두 금고 분리와 복구, 디스크 부족, 잠금 중단, 브라우저별 설치·해제와 업데이트 실패 후 원상 복귀를 재현한다. 소유자는 공증 빌드 2에서 `Hidden` 표시를 확인한 뒤 추가 VoiceOver 음성 시험을 생략하기로 했다. `scripts/test-disk-full.sh`와 `--apfs`는 임시 HFS+와 APFS에서 저장 계층을 시험한다. `--apfs --ui`는 128 MiB APFS 이미지에서 실제 앱의 저장 오류와 재시도를 시험한다. [검증 기록](verification-results.md)
- [Apple 공증 절차](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)에 따라 앱과 도구를 Developer ID로 서명하고 공증한 후보에 `scripts/check-release.sh /path/to/Vaulta.app EXPECTED_TEAM_ID`를 실행한다. [업데이트와 원복 절차](updates.md)로 두 빌드의 서명, 버전 및 교체 직후의 검증 실패를 시험한다. 이 Mac에서 공증 빌드 1→2, 2→3, 3→4, 4→5, 5→6의 교체와 원복을 확인했다. 빌드 4는 ZIP 재추출 후 Gatekeeper 평가와 직접 실행을, 빌드 5는 같은 배포 평가와 서명된 CLI의 병렬 첨부 시험을 통과했다. 빌드 6은 ZIP 재추출 후 Gatekeeper와 배포 평가를 통과했다. 서명이 처음 평가되는 오프라인 Mac 또는 macOS VM의 Finder 첫 실행과 업데이트·원복은 확인이 필요하다. 개발용 서명은 거부한다. 확장은 각 브라우저의 배포 서명과 변조 거부를 별도 확인한다. 이 저장소는 실제 인증서나 공증 자격증명을 포함하지 않는다. [검증 기록](verification-results.md)
- [비공개 신고 안내](../SECURITY.md)를 따른다. 소유자 결정에 따라 GitHub 비공개 취약점 신고 기능은 활성화하지 않는다. 전용 비공개 채널은 아직 미확정이며 신고 검증은 보류 중이다. 공개 이슈에는 채널 마련 요청만 남긴다. 채널 확정 후 합성 신고로 신고자와 권한 있는 담당자만 대화에 접근할 수 있는지, 접수와 회신이 모두 가능한지 확인한다.
