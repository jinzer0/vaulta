# macOS 직접 배포 업데이트 검증

실험용 수동 절차다. [공개 전 점검](release.md)과 독립 검토는 아직 남아 있다. 업데이트 도구는 지정한 로컬 앱 번들만 읽고 교체한다. 다운로드, 자동 실행, 최초 설치, 확장 업데이트 및 금고 마이그레이션은 수행하지 않는다.

## 검증 조건

- macOS 14 이상에서 신뢰할 수 있는 별도의 체크아웃과 Apple 개발 도구를 준비한다. 앱, 브라우저 연결, CLI를 종료하고 같은 사용자만 변경할 수 있는 설치 폴더에서 일반 사용자 권한으로 실행한다. 후보와 기존 앱은 서로 분리된 디렉터리에 둔다. 후보에서 꺼낸 도구나 Team ID를 사용하지 않는다.
- 기존 앱과 후보 모두 Developer ID Application 서명 및 앱에 첨부한 공증 티켓이 필요하다. [Apple의 서명 요건](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)에 따라 앱, native-host, vaulta에 Apple 발급 체인, Developer ID 발급자·인증서와 사전에 확인한 동일 Team ID를 요구한다. 앱의 서명 식별자는 `dev.vaulta.experimental`이다. 임시 서명한 개발 빌드는 사용할 수 없다.
- [공증 티켓 첨부](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) 후 `stapler validate`와 Gatekeeper 실행 평가를 거친다. 도구가 없거나 검사 결과가 실패하면 중단한다. 스크립트가 배포 서버에 접속하지는 않지만 시스템의 신뢰 평가에서 네트워크 접근을 시도할 수 있다. 오프라인 작동 여부는 별도로 네트워크를 차단한 Mac에서 확인해야 한다.
- 이 배포 형식은 일반 파일과 디렉터리만 사용한다. 링크 및 내부의 다른 볼륨을 허용하지 않는다. `CFBundleShortVersionString`은 숫자 세 부분을 비교해 기존 이상이어야 하고, `CFBundleVersion`은 버전이 바뀌어도 항상 증가하는 양의 정수 문자열이어야 한다. 각 수는 1~9자리이고 불필요한 앞자리 0을 허용하지 않는다. 비교 기준은 현재 설치본이다. 수동으로 교체한 설치본의 과거 최고 빌드 번호는 추적하지 않는다.

## 별도 시험 Mac에서의 순서

실제 배포 서명을 준비한 뒤 일회용 설치 폴더와 합성 데이터로 진행한다. 아래의 `EXPECTED_TEAM_ID`는 신뢰할 수 있는 별도 경로에서 확인한 10자리 값으로 설정한다.

```sh
scripts/check-release.sh "/path/to/candidate/Vaulta.app" "$EXPECTED_TEAM_ID"
scripts/install-update.py "/path/to/installed/Vaulta.app" "/path/to/candidate/Vaulta.app" "$EXPECTED_TEAM_ID"
```

1. 설치 폴더에 잠금을 건 뒤 기존 앱부터 검사한다. 설치 폴더 안의 비공개 임시 디렉터리로 후보를 복사하고 복사본의 서명과 버전을 검사한다. 서명 검사마다 별도 시험 복사본의 주 실행 파일을 변조해 거부되는지도 확인한다.
2. 같은 볼륨에서 `renamex_np(RENAME_SWAP)`으로 두 번들을 교환한다. 복사, 사전 검사 또는 교환이 실패하면 기존 앱을 그대로 둔다. 교환을 지원하지 않는 파일시스템에서는 중단한다.
3. 설치 경로를 다시 검사한다. 실패하면 즉시 두 번들을 원래 위치로 교환한다. 복원마저 실패하면 오류에 표시된 `.vaulta-update-*/Vaulta.app`에 이전 앱을 보존한다. 성공 시 임시 디렉터리와 이전 앱을 정리한다. 정리 중 오류가 나면 설치본을 유지하고 남은 작업 경로를 오류 출력에 표시한다.
4. 복원 실패 또는 강제 종료 시 앱을 실행하지 말고 두 경로를 보존한다. 신뢰하는 기존 빌드 기록과 대조하고 `check-release.sh`를 다시 통과한 원본을 별도 경로에 확보한 후 수동으로 복원한다. 강제 종료 시 자동 복구, 디스크 장애 내구성, 같은 사용자 권한의 악성 프로세스에 의한 동시 변경 방지는 보장하지 않는다.

## 신뢰하는 ZIP 두 개로 오프라인 업데이트

연결할 수 있는 배포 환경에서 최종 ZIP 두 개를 각각 재추출해 `check-release.sh`를 통과시킨다. 그 ZIP들의 SHA-256과 Team ID를 독립적으로 신뢰하는 배포 기록에서 확인한다. 키트에 동봉된 해시 목록은 운반 중 파일의 일관성을 확인하는 용도다.

```sh
scripts/install-update.py "/path/to/installed/Vaulta.app" "$CANDIDATE_ZIP" "$EXPECTED_TEAM_ID" \
  --offline-pinned "$INSTALLED_ZIP" "$INSTALLED_SHA256" "$CANDIDATE_SHA256"
```

두 ZIP을 비공개 경로에 복사한 뒤 고정 SHA-256과 일치할 때만 추출한다. 현재 앱은 이전 ZIP과, 스테이징과 교체 후 앱은 후보 ZIP과 파일 내용·권한·ACL·확장 속성이 일치해야 한다. macOS가 관리하는 격리·출처·사용자 승인 속성은 비교에서 제외하고 복사 시 보존한다. 엄격한 Developer ID 서명과 Apple의 `notarized` 요건, Gatekeeper의 `Notarized Developer ID` 판정을 요구한다. 검사 실패 시 교체 전에 중단하거나 기존 앱을 원복한다.

이 경로는 연결된 배포 환경에서 수행한 공증 티켓 검사를 정확히 같은 ZIP에 결부한다. 오프라인 환경에서 새로 등록된 공증 철회는 확인할 수 없다. 연결 상태의 표준 명령은 기존과 같이 매번 `stapler validate`를 실행한다. [Apple 공증 워크플로](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## 자동 시험과 남은 검증

`python3 -m unittest discover -s tests -p 'test_update.py'`로 임시 번들에서 실제 macOS 복사와 디렉터리 교환, 버전 거부, 재검사 실패 후 복원을 확인한다. 정상 서명 판정과 일부 장애를 모의 처리한다. 별도 합성 실행 파일은 실제 `codesign`으로 임시 서명한 뒤 배포 조건 불일치와 도우미 변조 거부를 검사한다.

최종 검증 중 `KeyboardInterrupt`를 주입한 회귀 시험에서 이전 앱의 디렉터리와 바이트가 복원됐다. 같은 장애를 공증 빌드 1→2의 실제 교체 직후에 주입해 빌드 1의 바이트, 권한, inode와 배포 검사 통과를 다시 확인했다. 별도 실행에서는 세 배포 검사를 통과한 뒤 정리가 시작되기 직전에 실패를 주입했다. 설치된 빌드 2와 남아 있는 빌드 1의 전체 내용과 권한을 원본과 대조했고, 빌드 1의 원래 inode와 정리 안내를 확인했다.

터미널에서 실행한 업데이트 도구는 최종 검사가 끝나기 전 받은 `SIGINT`와 `SIGTERM`을 기록한다. 디렉터리 교환 전에는 작업을 취소하고, 교환 뒤에는 이전 앱을 원복한 뒤 종료한다. 실제 디렉터리 교환과 별도 프로세스를 사용하는 회귀 시험으로 확인했다. 공증 ZIP을 새로 추출한 빌드 1→2와 6→7의 설치 경로에서 새 후보가 배포 검사를 통과하자마자 `SIGTERM`을 보낸 별도 시험에서는 종료 코드 143, 이전 앱의 inode·내용·권한과 서명 검증, 인접 합성 파일과 원본 배포본의 보존을 확인했다.

공증 빌드 9→10의 고정 ZIP 업데이트에서도 교체 후 최종 검사를 통과한 시점에 `SIGTERM`을 보냈다. IP 송신을 차단한 시험 프로세스는 143으로 종료했고 빌드 9의 inode·파일·권한·서명 및 인접 합성 금고를 보존했다. 배포 ZIP 두 개의 원래 해시도 재확인했다.

이 Mac에서 Developer ID로 서명하고 공증한 빌드 1을 서로 다른 임시 폴더에 복사해 같은 빌드의 재설치를 거부하고 기존 설치본의 바이트와 서명이 유지되는지 확인했다.

## 공증 빌드 10에서 11로 업데이트

두 공증 ZIP에서 새로 꺼낸 앱을 시험했다. 연결된 표준 검사와 고정 ZIP 검사 모두 실제 교체 후 빌드 11을, 교체 직후 검증 실패를 유도한 뒤 빌드 10을 확인했다. 인접 합성 금고와 두 원본 배포물은 보존됐다. 고정 ZIP 실행은 시험 프로세스의 IP 접속이 거부되는 것도 확인했다. 이전 평가 이력이 없는 기기의 네트워크를 전부 끊고 Finder에서 처음 여는 검증은 남아 있다. [공증 ZIP과 키트](verification-results.md#공증-빌드-11과-확장-제출-zip)

## 공증된 빌드 1에서 빌드 2로 업데이트

이 Mac의 macOS 27.0 arm64에서 Vaulta 0.1.0 빌드 1과 빌드 2를 검증했다. 두 앱은 같은 Developer ID 팀으로 서명했고 Apple 공증 및 티켓 첨부를 마쳤다. 검증에는 임시 설치 폴더와 합성 파일만 사용했다. 실제 사용자 앱이나 금고에는 작업하지 않았다.

```sh
scripts/test-signed-update.py "/path/to/build-1/Vaulta.app" "/path/to/build-2/Vaulta.app" "$EXPECTED_TEAM_ID"
```

`--scenario upgrade` 또는 `--scenario rollback`을 붙이면 같은 배포 검사로 각 시나리오를 따로 실행할 수 있다. 각 실행은 자체 임시 설치 위치를 사용한다.

- **정상 교체** · 실제 `install-update.py` 명령으로 빌드 1에서 빌드 2로 교체했다. 설치본의 전체 파일 내용과 권한이 공증된 빌드 2와 일치했고, Gatekeeper와 티켓 검사를 통과했다.
- **교체 후 검사 실패** · 검증된 빌드 2가 설치 경로에 들어간 직후, 시험 코드가 해당 복사본의 `native-host` 한 바이트를 바꿨다. 실제 코드 서명 검사가 거부했고, 업데이트 도구가 같은 파일시스템의 교환을 되돌렸다. 빌드 1의 원래 설치 디렉터리 inode, 전체 파일 내용과 권한, 서명과 공증 티켓이 복원됐다.
- **보존과 실행** · 두 시나리오에서 인접 합성 파일과 원래 배포본이 유지됐고 임시 작업 폴더는 정리됐다. 후속 실행에서 교체된 빌드 2와 복구된 빌드 1의 앱을 각각 시작했고, 각 앱의 로컬 IPC가 CLI에 잠긴 상태를 보고했다.

같은 스크립트로 공증 ZIP에서 각각 새로 추출한 빌드 2와 3을 이 Mac에서 확인했다. 업데이트 후 빌드 3, 교체 직후 `native-host` 서명 검사 실패를 유도한 뒤에는 빌드 2의 원래 설치 디렉터리와 파일이 복원됐다. 두 경우 서명·티켓 검사와 인접 합성 파일 보존을 확인했다. [검증 결과](verification-results.md)

공증 빌드 3과 4의 추출본도 같은 방식으로 시험했다. 업데이트 후 빌드 4의 서명과 공증 티켓을 확인했다. 교체 직후의 검증 실패에서는 빌드 3의 원래 설치 디렉터리와 파일, 서명, 티켓을 복원했다. [검증 결과](verification-results.md)

공증 빌드 4→5의 정상 교체와 교체 직후 서명 실패 원복을 독립 프로세스에서 병렬로 검증했다. 정상 교체 뒤 빌드 5가 검증을 통과했고, 실패를 유도한 실행에서는 빌드 4의 원래 inode와 파일 내용·권한이 복원됐다. 양쪽 ZIP에서 재추출한 원본과 인접 합성 금고도 보존됐다. Apple 신뢰 평가가 가능한 이 Mac의 결과다.

같은 Mac에서 공증 빌드 5→6의 정상 교체도 통과했다. 교체 직후 `native-host` 한 바이트를 바꾼 시험에서는 서명 검증이 실패하고 빌드 5의 원래 inode, 파일 내용과 권한이 복원됐다. 재추출한 두 원본 및 인접 합성 금고의 보존도 확인했다.

공증 빌드 6→7에서도 정상 교체와 교체 직후 `native-host` 변조에 따른 빌드 6 원복을 확인했다. 교체 실패 시험에서 기존 설치의 inode·바이트·권한과 인접 금고가 복원됐고 두 원본 ZIP의 재추출본도 보존됐다.

별도 시험에서는 업데이트 프로세스와 그 자식 프로세스의 네트워크만 차단했다. 빌드 6의 공증 티켓 검사에서 `stapler validate`가 종료 코드 68을 반환해 교체 전에 중단됐다. 빌드 6의 inode·바이트·권한, 빌드 7 후보와 인접 시험 파일이 보존됐다. 이 시험에서 Mac 전체의 연결은 유지됐다. 새 환경의 오프라인 설치·교체·원복에는 별도 실측이 필요하다.

Apple은 첨부한 티켓을 Gatekeeper가 오프라인에서 사용할 수 있다고 설명한다. 공증 도구의 CloudKit 접근도 별도로 명시한다. 따라서 Finder 첫 실행의 Gatekeeper 판정과 현재 업데이트 도구의 `stapler validate` 결과를 각각 기록한다. [Apple 공증 절차](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) · [Apple 배포 시험 안내](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)

## 네트워크가 차단된 경우

같은 Mac에서 업데이트 시험 프로세스와 자식의 네트워크 접근을 차단했다. 기존 앱의 `stapler validate`가 CloudKit 조회 중 오류 68로 종료되어 교체 전에 중단됐다. 배포 검사에서 오류가 난 단계와 종료 코드를 표시한다.

공증 빌드 4를 새로 풀어 같은 프로세스 제한으로 대조했다. `stapler validate`는 티켓이 붙은 원본에서 오류 68, 티켓을 제거한 시험 사본에서 오류 65를 반환했다. Gatekeeper는 두 사본을 모두 승인했다. `syspolicy_check distribution`은 티켓을 제거한 사본을 거부했지만 티켓이 손상된 사본과 빌드 3의 티켓으로 바꾼 사본을 승인했다. 이 Mac은 이미 해당 빌드를 평가한 상태였고 시스템 신뢰 서비스는 따로 격리하지 않았다.

`man codesign`에서 `--check-notarization`은 온라인 공증 조회를 요청하는 옵션이다. 명령 프로세스의 네트워크 접근을 차단한 상태에서 첨부 티켓이 정상인 빌드 4, 티켓을 제거한 사본, 손상시킨 사본, 빌드 3의 티켓으로 바꾼 사본에 엄격한 코드 서명과 이 옵션을 적용했다. 이 Mac에서는 네 사본 모두 종료 코드 0이었다. 이 결과는 각각의 첨부 티켓 자체를 검증했다는 근거가 되지 않는다.

Apple은 첨부 티켓으로 Gatekeeper가 오프라인에서도 공증을 확인할 수 있다고 안내한다. [실기기 시험](device-checks.md)에서는 연결을 끈 상태에서 Finder 첫 실행과 `stapler validate`를 포함한 업데이트·원복을 각각 실행하고 판정을 따로 기록한다. 다른 팀이 실제로 서명한 후보, 물리적 디스크 부족과 전원 중단도 별도 시험으로 기록한다. [Apple 공증 안내](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

### 고정 배포본을 사용한 사전 시험

공증 빌드 1·2와 6·7의 ZIP을 복사하기 전에 고정 SHA-256을 대조했다. 각각 새로 추출해 연결이 있는 상태에서 기존 배포 검사로 서명, 티켓과 Gatekeeper 판정을 확인했다. 별도 시험 프로세스와 자식의 네트워크를 차단한 뒤 같은 ZIP에서 다시 추출했다. 시험 프로세스의 소켓 연결은 권한 오류로 거부됐다. 이 Mac에는 두 빌드 쌍의 평가 이력이 있으며 시스템 신뢰 데몬의 통신은 별도로 차단하지 않았다.

시험 코드가 기존 설치본과 스테이징한 후보, 교체 직후의 설치본을 각 고정 배포본과 대조했다. 경로·파일 내용·권한과 macOS가 생성하는 격리 및 출처 속성을 제외한 확장 속성을 비교했다. 앱과 도우미의 Developer ID 서명, 앱의 Apple `notarized` 요건과 Gatekeeper의 `Notarized Developer ID` 판정도 요구했다. 두 쌍 모두 정상 교체가 끝났다. 교체 직후 시험용 사본의 첨부 티켓을 변경하자 고정 배포본 비교가 거부했고, 이전 앱의 inode·내용·권한과 인접 합성 파일이 원복 및 보존됐다.

공증 빌드 1·2의 원래 ZIP에 `38638fa`의 배포·업데이트 시험 스크립트 네 개를 담아 `Vaulta-M1-build1-2-offline-pinned-kit-38638fa.zip`을 갱신했다. 새 ZIP을 재추출해 여섯 항목의 해시와 실행 권한을 대조했다. SHA-256은 `592f24d4300af549226efe46e21affdb30dd0b0415ff4dfed3ed759d54e1272d`다. 시험 프로세스와 자식의 IPv4·IPv6 송신을 차단한 뒤 실제 1→2 교체, 교체 후 시험용 티켓 변경으로 1 원복, 인접 합성 금고와 원본 두 ZIP의 보존을 확인했다.

사전 시험에서는 별도의 검증 함수를 주입했다. 이후 실제 업데이트 명령과 실기기 스크립트에 `--offline-pinned`를 연결했다. 같은 프로세스 제한으로 빌드 1→2와 6→7의 정상 교체, 교체 이후 시험용 티켓 변경에 따른 원복, 인접 합성 파일과 원본 배포본의 보존을 재확인했다. 기존 번들의 확장 속성이나 ACL만 변경해도 교체 전에 거부됐다. 새 macOS에서 네트워크를 끈 상태의 Finder 첫 실행과 교체·원복 결과는 실기기 시험지에 남긴다. [Apple 공증 워크플로](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
