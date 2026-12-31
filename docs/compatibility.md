# KDBX 상호 운용 실험

## 결정

실험용 제품 코덱은 [수정한 openvireo-kdbx 1.2.2](../vendor/openvireo-kdbx/NOTICE)다. [KDBX 4.1 명세](https://keepass.info/help/kb/kdbx.html)와 [필드 매핑 및 한도](../crates/vault-kdbx/README.md)를 기준으로 한다. 아래 비교에서 수정 전 라이브러리는 4.x의 검사 대상 필드를 보존했지만 3.1을 저장하면 버전이 바뀌었다. **3.1과 외부 앱 작성본은 읽기 전용**이다. 호환되는 4.x만 별도 편집용 사본을 만들 수 있다. 생성자, 문서 지문, 지원 설정과 버전을 검사한다. 자동 마이그레이션은 제공하지 않는다. 가져오기는 표현 가능한 항목 복사이며 원본을 그대로 보존하는 백업은 암호화 파일 내보내기로 만든다.

| 후보 | 라이선스 | 관측 결과 |
|---|---|---|
| [openvireo-kdbx 1.2.2](https://docs.rs/openvireo-kdbx/1.2.2/ov_kdbx/) | MIT 또는 Apache-2.0 | 3.1은 변환, 4.0과 4.1은 비교 항목 일치 |
| [keepass 0.18.14](https://docs.rs/keepass/0.18.14/keepass/) | MIT | 3.1과 4.0을 읽고 저장을 거부함. 4.1에서 미지의 XML이 달라짐 |
| [keepassxcr 0.3.1](https://docs.rs/keepassxcr/0.3.1/keepassxcr/) | GPL-3.0-or-later | 비교 항목 일치. 입력 파일 생성기도 같으므로 별도 실험 워크스페이스에서만 사용 |

## 실행과 해석

macOS 27.0 (26A425) arm64에서 KeePassXC 2.8.0-1 arm64 CLI, MacPass 0.8.2 (26031)에 포함된 KeePassKit 3.3.1 (2602)을 사용했다. 두 앱의 코드 서명을 검사했다. MacPass는 [공개 프레임워크 API](https://github.com/MacPass/KeePassKit)로 실행했으며 GUI 시험은 남았다. 제품이나 배포물에 외부 앱을 번들하지 않는다.

```sh
cargo test --locked --manifest-path experiments/kdbx/Cargo.toml
KEEPASSXC_CLI=/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli \
MACPASS_APP=/Applications/MacPass.app scripts/compatibility.sh
```

환경 변수를 생략하면 해당 외부 도구를 제외한다. [생성기](../experiments/kdbx/src/main.rs)는 합성 계정과 임시 키 파일만 사용한다. 입력마다 비밀번호 단독과 32바이트 키 파일 조합을 시험한다. 3.1과 4.0은 AES-256과 AES-KDF, 4.1은 ChaCha20과 Argon2id를 사용한다. 별도의 코덱 시험이 여러 알고리즘 조합을 검사한다. 원본은 수정하지 않고 각각 새 경로에 저장한다.

`Edit=false`는 값을 바꾸지 않은 저장이다. KeePassXC CLI의 경우 같은 사용자명을 다시 지정한다. `true`는 사용자명 하나만 변경한다. openvireo로 결과를 다시 열어 버전, 암호와 KDF 설정, 그룹·항목 UUID, 필드 값과 보호 속성, 이력, 사용자 데이터, 미지의 XML, 첨부 이름과 참조 대상 바이트를 대조한다. `ok`는 이 비교에서 차이가 없었다는 뜻이다. `history`에는 클라이언트가 새 이력을 추가한 경우도 포함된다. OTP·참조·패스키 표식은 문자열 보존을 시험한다. 실제 인증과 모든 확장 속성 보존은 이 표로 입증할 수 없다.

## 편집용 사본 검증

[제품 경로 시험](../crates/vault-core/tests/external.rs)에서는 Vaulta에서 만든 4.1 파일을 두 외부 도구로 각각 편집했다. Vaulta에서 외부 저장본을 읽기 전용으로 열고 편집용 사본을 만들어 사용자명을 바꿨다. 같은 외부 도구로 사본을 다시 편집한 후 Vaulta에서 재열었다. 비밀번호 단독과 키 파일 조합 모두에서 사용자명 변경, 기존 비밀번호와 첨부 바이트, 외부 원본 불변을 확인했다. [Swift 연동 시험](../apps/macos/Tests/VaultaTests/EditableCopyTests.swift)으로 KeePassXC가 편집한 파일도 확인했다.

외부 저장본과 사본을 각각 다시 열어 생성자와 Vaulta 문서 지문을 제외한 모델 전체를 대조한다. 항목에는 사용자 필드 네 유형, 참조 문자열, 패스키 형식의 합성 표식, 보호된 OTP와 첨부 두 개가 있다. 외부 저장본에서 파생한 별도 합성 파일에 이력과 XML 확장을 추가하고, 사본 생성과 사용자명 편집 후 보존 여부를 확인했다. 이력의 속성이 사라질 수 있는 파일은 사본 생성을 거부한다. 이 시험의 참조와 패스키 표식은 실제 외부 인증 시험에 사용하지 않는다.

외부 도구는 호출마다 별도 홈과 설정 디렉터리를 사용한다. 실패 시 도구의 원래 출력은 숨기고 버전·키 파일 여부·편집 여부·오류 단계나 종료 코드만 남긴다. 실패한 요청을 자동 재시도하지 않는다.

사본은 원래 키와 파일 버전을 유지하고 생성자와 Vaulta 문서 지문을 갱신한다. XML 속성과 값, 반복 요소의 순서, 지원하는 헤더와 첨부 참조를 검사한다. 빈 컬렉션 등 [명시한 표현 차이](../crates/vault-kdbx/README.md)는 허용한다. 표현할 수 없는 확장 요소가 있거나 사용자가 직접 읽기 전용을 선택하면 사본 생성을 허용하지 않는다. 이미 다른 제품이 삭제한 정보는 복구할 수 없다.

[상위 프로젝트의 합성 파일](https://github.com/openvireo/openvireo-core/blob/f3ba085f0f8a625228f8dcaf49c93e5253db6090/corpus/kdbx/SOURCE.md)을 사용하는 [추가 시험](../scripts/test-codec-fixtures.sh)은 매니페스트, 금고 12개, 키 파일 2개의 SHA-256을 확인한 뒤 실행한다. 이 시험은 XML 읽기·쓰기 경로, 미지의 요소 배치와 출력 크기 추정을 점검한다.

## 외부 저장본을 기준으로 한 재저장

위 명령에 외부 도구를 지정하면 [재저장 실험](../experiments/kdbx/src/main.rs)이 각 도구의 저장본에서 시작한다. openvireo로 읽은 뒤 메모리 사본 두 개를 각각 무편집 상태와 사용자명 하나를 새 값으로 바꾼 상태로 저장한다. 두 사본을 다시 열어 **외부 저장 직후의 값**과 위 비교 항목을 대조한다. 원본과 외부 저장본에는 쓰지 않는다. 결과는 표준 오류의 `resave` 행에 남으며 예상 밖 차이가 있으면 실패한다.

KeePassXC와 MacPass의 KeePassKit이 각각 저장한 12개 파일은 모두 KDBX 4.0이었다. 두 재저장 방식 모두 검사 항목에서 추가 차이가 없었다. 첫 저장 때 이미 바뀐 버전·이력·사용자 데이터·XML은 아래 표에 남는다. 재저장 결과만으로 외부 3.1·4.1 파일 보존이나 제품의 양방향 편집을 보장할 수 없다.

## 실측 결과

| KDBX | Key file | Writer | Edit | Differences |
|---|---|---|---|---|
| 3.1 | false | openvireo | false | version |
| 3.1 | false | openvireo | true | version |
| 3.1 | false | keepass | false | save rejected |
| 3.1 | false | keepass | true | save rejected |
| 3.1 | false | keepassxcr | false | ok |
| 3.1 | false | keepassxcr | true | ok |
| 3.1 | false | KeePassXC | false | version,custom,xml |
| 3.1 | false | KeePassXC | true | version,history,custom,xml |
| 3.1 | false | MacPassKit | false | version,xml |
| 3.1 | false | MacPassKit | true | version,xml |
| 3.1 | true | openvireo | false | version |
| 3.1 | true | openvireo | true | version |
| 3.1 | true | keepass | false | save rejected |
| 3.1 | true | keepass | true | save rejected |
| 3.1 | true | keepassxcr | false | ok |
| 3.1 | true | keepassxcr | true | ok |
| 3.1 | true | KeePassXC | false | version,custom,xml |
| 3.1 | true | KeePassXC | true | version,history,custom,xml |
| 3.1 | true | MacPassKit | false | version,xml |
| 3.1 | true | MacPassKit | true | version,xml |
| 4.0 | false | openvireo | false | ok |
| 4.0 | false | openvireo | true | ok |
| 4.0 | false | keepass | false | save rejected |
| 4.0 | false | keepass | true | save rejected |
| 4.0 | false | keepassxcr | false | ok |
| 4.0 | false | keepassxcr | true | ok |
| 4.0 | false | KeePassXC | false | custom,xml |
| 4.0 | false | KeePassXC | true | history,custom,xml |
| 4.0 | false | MacPassKit | false | xml |
| 4.0 | false | MacPassKit | true | xml |
| 4.0 | true | openvireo | false | ok |
| 4.0 | true | openvireo | true | ok |
| 4.0 | true | keepass | false | save rejected |
| 4.0 | true | keepass | true | save rejected |
| 4.0 | true | keepassxcr | false | ok |
| 4.0 | true | keepassxcr | true | ok |
| 4.0 | true | KeePassXC | false | custom,xml |
| 4.0 | true | KeePassXC | true | history,custom,xml |
| 4.0 | true | MacPassKit | false | xml |
| 4.0 | true | MacPassKit | true | xml |
| 4.1 | false | openvireo | false | ok |
| 4.1 | false | openvireo | true | ok |
| 4.1 | false | keepass | false | xml |
| 4.1 | false | keepass | true | xml |
| 4.1 | false | keepassxcr | false | ok |
| 4.1 | false | keepassxcr | true | ok |
| 4.1 | false | KeePassXC | false | version,custom,xml |
| 4.1 | false | KeePassXC | true | version,history,custom,xml |
| 4.1 | false | MacPassKit | false | version,xml |
| 4.1 | false | MacPassKit | true | version,xml |
| 4.1 | true | openvireo | false | ok |
| 4.1 | true | openvireo | true | ok |
| 4.1 | true | keepass | false | xml |
| 4.1 | true | keepass | true | xml |
| 4.1 | true | keepassxcr | false | ok |
| 4.1 | true | keepassxcr | true | ok |
| 4.1 | true | KeePassXC | false | version,custom,xml |
| 4.1 | true | KeePassXC | true | version,history,custom,xml |
| 4.1 | true | MacPassKit | false | version,xml |
| 4.1 | true | MacPassKit | true | version,xml |
