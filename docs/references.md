# Phase 0 비교 기록

2026-12-31 기준으로 파일 실험과 문서 조사를 구분한다. 시험 계정을 만들거나 실제 서비스에 연결하지 않았다. 추가 비교 시에는 OS, 배포 채널, 버전과 빌드, 계정 종류, 요금제, 베타 여부, 서버 설정 및 관측값을 남긴다.

| 제품 | 검토한 범위 | 라이선스·요금과 확인할 흐름 |
|---|---|---|
| [KeePassXC](https://github.com/keepassxreboot/keepassxc) | macOS 27.0 arm64, 2.8.0-1 CLI, 로컬 파일, 계정 없음 | GPL-2 또는 GPL-3 및 별도 고지. [편집 실험](compatibility.md) 수행, GUI·확장 사용성은 남음 |
| [MacPass](https://github.com/MacPass/MacPass) | 같은 기기, 0.8.2 (26031)의 KeePassKit 3.3.1 (2602), 로컬 파일 | GPLv3 계열 앱, 번들 프레임워크 경로만 실측 |
| [Keyguard](https://github.com/AChep/keyguard-app) | [r20261228](https://github.com/AChep/keyguard-app/releases/tag/r20261228), 미설치 | 개인 사용 조건과 프리미엄 구분. KDBX의 사용자 필드와 서비스 계정을 별도로 비교할 것 |
| [Vaultwarden](https://github.com/dani-garcia/vaultwarden) | [1.38.0](https://github.com/dani-garcia/vaultwarden/releases/tag/1.38.0), 별도 서버 미구성 | AGPL-3.0. 호환 클라이언트의 기능과 서버에서만 제공하는 기능을 분리할 것 |
| [Bitwarden clients](https://github.com/bitwarden/clients) | [browser 2026.11.3](https://github.com/bitwarden/clients/releases/tag/browser-v2026.11.3) 및 [desktop 2026.11.2](https://github.com/bitwarden/clients/releases/tag/desktop-v2026.11.2), 미설치 | GPL-3.0과 별도 Bitwarden 조건. 브라우저 선택과 잠금 후 동작을 조합별 확인할 것 |
| [Strongbox](https://github.com/strongbox-password-safe/Strongbox) | [소스 c70fc7b](https://github.com/strongbox-password-safe/Strongbox/tree/c70fc7b021d9dfa2b18a6d7e13406e717dd5251a), 배포 빌드 미확인 | AGPL-3.0 저장소. 로컬 파일 선택과 다시 열기·복구 단계 비교 필요 |
| [KeePassium](https://github.com/keepassium/KeePassium) | [2.7.178](https://github.com/keepassium/KeePassium/releases/tag/2.7.178), 미설치 | GPLv3 저장소. 문서 접근권한과 잠금 해제·키 파일 선택 비교 필요 |

미설치 제품의 특정 빌드, 계정별 동작과 유료 기능은 검증하지 않았다. 제품별 설계 참고 자료이며 기능 동등성이나 라이선스 양립성을 입증하지 않는다.
