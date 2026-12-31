# Vaulta CLI 실험판

합성 데이터로만 시험한다. CLI는 실행 중인 Mac 앱의 인증된 로컬 소켓에 연결한다. 앱이 응답하지 않으면 작업을 중단한다. 금고를 여는 작업과 데이터 조회·변경은 앱에서 건별로 승인한다. 앱의 명령 승인 화면에서 프로세스와 작업, 대상, 공개할 필드를 확인한다. 파이프 뒤의 프로그램은 앱이 확인할 수 없으므로 신뢰하는 수신자에게만 연결한다.

저장소 루트에서 `cargo build -p vault-cli`로 빌드한다. 아래 예의 `vaulta`는 `target/debug/vaulta`다. `vaulta --help`와 각 하위 명령의 `--help`에서 옵션을 확인할 수 있다.

## 금고와 세션

```sh
vaulta create demo.kdbx --timeout 300
vaulta status --all
vaulta --vault "$HANDLE" configure
vaulta lock
vaulta unlock demo.kdbx
```

- 비밀번호는 화면에 표시하지 않는 프롬프트로 받는다. 입력 도중 Ctrl+C 또는 Ctrl+D를 누르면 제출하지 않고 종료한다. 자동화에서는 `--password-stdin`으로 파이프나 파일에서 첫 UTF-8 줄을 읽는다. 표준 입력이 터미널이면 이 옵션을 거부한다. 인자나 환경 변수로 비밀번호를 받지 않는다.
- `--keyfile`은 선택 사항이다. `rotate`는 비밀번호와 키 파일을 함께 교체하며 키 파일을 생략하면 기존 키 파일을 제거한다. `unlock --read-only`로 읽기 전용 세션을 열 수 있다.
- `$HANDLE`에는 현재 열린 세션의 `vault` 값을 넣는다. 열린 금고가 하나뿐이면 선택을 생략할 수 있다. `configure`는 현재 핸들만 JSON 파일에 저장한다. 잠금 해제 후 핸들이 바뀌면 `status --all`로 새 값을 확인하고 다시 설정한다. 이전 요청은 재개하지 않는다.
- 선택은 `--vault`, `VAULTA_VAULT`, 설정 파일의 `vault` 순으로 적용한다. 설정 파일은 `--config`, `VAULTA_CONFIG`, `~/.vaulta/config.json` 순으로 찾는다. 소켓 디렉터리는 기본적으로 `~/.vaulta`다. 테스트에서는 앱과 CLI에 동일한 절대 경로를 `VAULTA_RUNTIME_DIR`로 지정한다.

## 항목과 도구 연결

```sh
vaulta set-group Team --search true
vaulta add <<'JSON'
{"title":"Demo","kind":"login","group":"Team","username":"alice"}
JSON
vaulta search Demo
vaulta get "$ID"
vaulta get "$ID" --fields username,urls
vaulta get "$ID" --fields username --template 'user={{username}}'
vaulta edit "$ID" <<'JSON'
{"favorite":true}
JSON
vaulta attach "$ID" sample.bin < sample.bin
vaulta attachment "$ID" sample.bin > received.bin
vaulta remove-attachment "$ID" sample.bin
vaulta generate passphrase --words 5
vaulta trash "$ID"
vaulta restore-entry "$ID"
```

`$ID`는 추가 또는 검색 결과의 항목 ID다. `add`와 `edit`는 ID를 제외한 JSON 객체를 읽는다. 수정할 필드만 입력한다. 휴지통에서 영구 삭제하려면 `delete "$ID" --confirm`을 실행한다. OTP가 등록된 항목은 `otp "$ID"`로 현재 코드와 남은 시간을 받는다.

`get`은 기본적으로 ID, 제목, 사용자 이름, 종류, 그룹만 출력한다. `--fields`에 지정할 수 있는 필드는 `id,title,username,kind,group,tags,favorite,urls,notes,password`다. SSH 비밀키, 사용자 지정 필드와 OTP 시드는 선택할 수 없다. 템플릿은 선택한 필드의 `{{이름}}`만 한 번 치환한다. 문자열은 그대로 전달하므로 셸 코드로 실행하지 않는다.

첨부파일은 표준 출력이 터미널이면 내보내기를 거부한다. JSON과 첨부파일 입력 한도는 10 MiB다. CLI는 최대 4 KiB를 출력할 때마다 세션 세대를 다시 확인한다. 확인과 운영체제 쓰기는 하나의 원자적 연산이 아니다. 이미 전송된 값은 회수할 수 없다. 출력 중 실패하면 수신자가 일부 데이터를 받았을 수 있으므로 종료 코드를 확인하고 불완전한 결과를 폐기한다.

## 데이터 작업

- `export copy.kdbx` 또는 `backup copy.kdbx`는 암호화된 사본을 새 경로에 쓴다. `backups`로 조회한 관리 백업을 `restore "$PATH_TO_BACKUP"`으로 복원한다.
- `import source.kdbx`는 새 ID로 항목을 추가한다. `merge source.kdbx`는 같은 ID와 내용의 항목을 건너뛰고 ID가 같지만 내용이 다르면 작업을 중단한다. 두 명령 모두 원본 금고의 비밀번호를 입력한다.
- `analyze`는 휴지통을 제외한 총 항목 수, 비어 있지 않은 12자 미만 비밀번호의 항목 수, 같은 비밀번호를 재사용한 항목 수를 출력한다.

| 종료 코드 | 의미 |
| --- | --- |
| 0 | 성공 |
| 2 | 잘못된 명령, 설정, 선택 또는 입력 |
| 3 | 잠금 또는 세션 변경 |
| 4 | 승인 또는 정책 거부 |
| 5 | 앱과 인증된 연결을 사용할 수 없음 |
| 6 | 작업 실패 |
| 7 | 로컬 입출력 실패 |

`cargo test -p vault-cli`는 합성 금고와 별도 소켓에서 실행한다. `tests/workflow.rs`가 실제 앱 Rust 서비스의 승인을 자동 처리한다. 승인 대기 중 앱을 잠그면 CLI가 출력을 중단하며 재인증 후에도 이전 요청이 남지 않는지 확인한다.

`interactive_terminal`은 `/usr/bin/python3`으로 가상 터미널을 열어 비밀번호가 보이지 않는지 확인한다. 입력 중 Ctrl+C, Ctrl+D 또는 외부 신호(`SIGINT`, `SIGTERM`, `SIGHUP`)로 중단한 뒤 터미널 설정과 금고 잠금 상태를 대조한다. 터미널에 표시되는 오류 문구와 `/bin/cat`에 전달되는 JSON과 템플릿 출력도 검사한다. `SIGKILL`에 의한 강제 종료에서는 터미널 설정 복구를 보장할 수 없다. SwiftUI 화면과 서명된 배포본의 사용성 검증은 별도다.
