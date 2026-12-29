<p align="center"><img src="../.github/icon.png" width="128" height="128" alt="자모모아"></p>

<h1 align="center">자모모아 — macOS 파일 이름 정규화</h1>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0A84FF?logo=apple&logoColor=white">
  <img alt="Universal: Apple Silicon + Intel" src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-5E5CE6">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="../LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"></a>
</p>

<p align="center"><a href="https://jamomoa.hobbyworker.me/ko/">웹사이트</a> · <a href="https://hobbyworker.me/ko/projects/jamomoa/">블로그</a> · <a href="mailto:support@hobbyworker.me">문의</a></p>

<p align="center"><a href="../README.md">English</a> · <b>한국어</b> · <a href="README.ja.md">日本語</a> · <a href="README.vi.md">Tiếng Việt</a></p>

macOS는 한글 파일 이름을 자모가 흩어진(NFD) 형태로 저장합니다. 그 파일을 다른 OS나
서비스로 옮기면 이름이 깨져 보이거나 검색 · 정렬에 걸리지 않습니다. 자모모아는 그런 이름을
조합형(NFC)으로 되돌려, 그 자리에서 이름을 바꿉니다.

먼저 보여 주고 나중에 바꿉니다. 끌어다 놓으면 목록만 만들어지고, 합치기를 누르기 전까지
디스크는 그대로입니다. 한글만이 아니라 일본어 탁점(が = か + U+3099)과 베트남어 성조
부호(ế = e + U+0302 + U+0301)도 같은 방식으로 다룹니다.

이 저장소의 소스는 MIT 라이선스입니다. 배포되는 앱의 몇 가지는 여기에 없습니다 — 아이콘,
설정 창의 탭 하나, 업데이트.

## 기능

- **직접 변환** — 파일이나 폴더를 끌어다 놓으면 안쪽까지 훑어 항목마다 상태(분해됨 ·
  합쳐짐 · 일반)를 붙인 목록을 만들고, 누른 행만 합치거나 분해합니다
- **자동 폴더** — 등록한 폴더에 새로 들어오는 파일을 알아서 합칩니다. 폴더는 보안 범위
  북마크로 기억해 다시 실행해도 이어집니다
- **압축** — 윈도우에서도 이름이 깨지지 않는 zip을 만듭니다. zip 안의 이름은 합친 꼴로 UTF-8 표시를 붙여
  적고, 윈도우에서 쓸 수 없는 문자는 `_`로 바꾸고, `.DS_Store` 같은 것은 뺍니다. 원본 파일은 그대로 둡니다
- **Finder 서비스** — 우클릭 ▸ 서비스의 합치기 · 분해 · 열기 · 압축
- **단축어** — 파일 합치기 · 파일 분해 · 텍스트 합치기 · 텍스트 분해
- Finder 같은 목록(열 · 정렬 · 여러 행 선택), 행마다 고르는 빠른 실행 버튼, 창 아래의
  빠른 옵션 바
- 다른 항목을 덮어쓰지 않는 이름 바꾸기, 서로를 되돌리는 합치기와 분해, 읽지 못한 항목은 빠뜨리지 않고
  알림 (→ [파일을 다루는 방식](#파일을-다루는-방식))
- 메뉴 막대 앱, 로그인 시 실행, Dock 아이콘 선택, 전역 단축키, 설정 내보내기 · 가져오기 ·
  초기화, 밝게 · 어둡게, 4개 언어(영어 · 한국어 · 일본어 · 베트남어)

## 파일을 다루는 방식

자모모아가 디스크에서 하는 일은 이름 바꾸기 하나입니다. 파일의 내용을 읽거나 고치지 않고, 지우거나 옮기지도
않습니다. 압축은 새 zip을 만들 뿐 원본은 그대로 둡니다.

- **다른 항목을 덮어쓰지 않습니다.** 바꾸려는 이름을 다른 항목이 이미 쓰고 있으면 그 이름 바꾸기만 실패하고 두 항목은
  그대로 남습니다. APFS에서는 확인과 이름 바꾸기가 한 번의 호출(`renamex_np`의 `RENAME_EXCL`)이고, 그 호출이 없는
  볼륨에서는 먼저 확인한 다음 바꿉니다
- **합치기와 분해는 서로를 되돌립니다.** 표준 정규화(NFC · NFD)는 몇몇 글자를 아예 다른 글자로 바꿔 버리고, 그러면
  되돌릴 수 없습니다 — 일본어 인명에 쓰는 옛 글자꼴의 한자(호환 한자), 옴 기호(Ω) 같은 글자입니다. 자모모아는 그런
  글자를 그대로 두고 이름의 나머지만 합치거나 분해합니다
- **내려받은 파일은 이름을 바꾼 뒤에도 처음 열 때 확인을 거칩니다.** macOS는 인터넷에서 받은 파일에 표시를 해 두는데,
  이런 앱이 이름을 바꾸면 그 표시가 지워집니다. 자모모아는 표시를 되돌려 놓습니다. 다만 그 뒤로는 표시에 파일을 받은
  앱이 JamoMoa로 적힙니다. 직접 만든 스크립트처럼 표시가 없던 파일에는 붙지 않습니다
- **읽지 못한 항목은 빠뜨리지 않고 알립니다**

### Mac의 디스크가 아닌 볼륨

이름을 어떤 꼴로 저장할지 볼륨이 정하는 곳이 있습니다. 그런 볼륨의 이름을 다룰 때만 그 창에서 알려 줍니다.

| 볼륨 | macOS가 이름을 두는 방식 | 자모모아가 하는 일 |
|---|---|---|
| APFS | 쓴 그대로 | 합치기 · 분해 |
| exFAT · FAT(USB 메모리 · SD 카드), SMB 공유 폴더(NAS), UDF | 언제나 합친 꼴로 저장하고, 분해된 꼴로 보여 줍니다 | 이 Mac에서 넣은 파일의 이름은 이미 합친 꼴입니다. 합치기는 이름을 합친 꼴로 다시 저장합니다(이미 합친 이름은 달라지지 않습니다). 분해는 할 수 없고, 자동 폴더는 이름을 그대로 둡니다 |
| Mac OS 확장(HFS+) | 언제나 분해된 꼴로 저장합니다 | 합칠 수 없습니다. Mac의 디스크로 복사하면 그 사본의 이름은 합칠 수 있습니다 |
| NFS 공유 폴더 | 쓴 그대로 저장하고, 합친 이름과 분해된 이름을 서로 다른 이름으로 다룹니다 | 아래 |
| 그 밖의 종류 — 다른 회사의 NTFS 드라이버(Paragon · Tuxera) · FUSE · WebDAV | 볼륨마다 다릅니다. 합친 이름과 분해된 이름이 같은 파일을 가리키는 곳 가운데에는, 이름의 꼴만 바꿔도 그 파일을 지우는 것이 있습니다 | 이름을 그대로 둡니다(아래) |

**다른 기기가 exFAT · FAT · SMB에 분해된 채 저장해 둔 이름.** macOS 27에서는 exFAT의 그런 이름을 합치기가 합친 꼴로 고쳐
저장하고, 다른 Mac의 디스크를 공유한 폴더에서도 그렇습니다. FAT과 대부분의 SMB 공유 폴더(NAS · 윈도우)에서는 이 Mac이 그
이름에 닿지 못해 합치기가 실패합니다. 두 꼴을 같은 이름으로 다루는 NAS와 macOS 26 이하의 exFAT에서는, 합쳐졌다고 나와도 분해된
채 남아 있을 수 있습니다.
그런 이름은 윈도우에서, 또는 그 볼륨이 달린 기기에서 바꾸세요.

**NFS 공유 폴더.** macOS는 NFS에서 파일을 분해된 이름으로 찾습니다. 그래서 이름을 합치면, 파일은 그대로 있고 윈도우와
리눅스에서는 그 이름이 바르게 읽히지만, 이 Mac의 Finder에는 보이지 않을 수 있고 보이더라도 Finder와 대부분의 앱에서 열리지
않습니다. 직접 변환 창은 합치기 전에 이것을 알리고, 자동 폴더 · Finder 서비스 · 단축어는 그런 이름을 합치지 않고 둡니다. 이름을
합친 파일이 든 폴더를 직접 변환 창에 넣고 거기서 이름을 분해하면 다시 열립니다. 공유 폴더를 `nfc` 마운트 옵션으로
연결하면(`mount -o nfc`, 늘 그렇게 하려면 `/etc/nfs.conf`에 `nfs.client.mount.options = nfc` — `man mount_nfs` 참고) macOS가
이름을 합친 꼴로 보내, 이름을 합친 파일이 이 Mac에서도 열립니다. 다만 그때는 서버에 분해된 채 저장된 이름이 이 Mac에 보이지
않으니, 그렇게 연결하기 전에 합쳐 두세요.

**그 밖의 볼륨.** 합친 이름과 분해된 이름이 같은 파일을 가리키는 볼륨에서 한 꼴을 다른 꼴로 바꾸는 것은 파일을 자기 자신
위로 옮기는 일이고, 어떤 볼륨은 그때 파일을 지웁니다. rclone으로 연결한 서버가 FUSE-T 1.2.9에서도 macFUSE 5.5.0에서도
그랬고, macOS 14.0의 exFAT · FAT 디스크도 그랬습니다. 볼륨의 종류만 보고는 어느 쪽인지 알 수 없으니, 재어 보지 않은 종류의
볼륨에서는 이름의 꼴을 바꾸지 않고 그 창에서 그렇다고 알립니다. 거기 있는 이름을 합치려면 그 볼륨이 달린 기기에서 이름을
바꾸거나, 파일을 Mac의 디스크로 옮겨 이름을 합친 뒤 다시 넣으세요. 두 꼴을 서로 다른 이름으로 다루는 볼륨은 NFS 공유 폴더와
똑같이 다룹니다.

**단축어가 넘기지 못하는 파일.** 단축어 앱은 몇몇 파일을 앱에 넘기지 못합니다 — macOS 27.3에서는 이름이 이미 합쳐진 파일, 이름이
합쳐진 폴더 안의 파일, NFS의 파일이 그랬고, 27.2에서는 exFAT의 파일도 그랬습니다. 그때 동작은 파일을 받지 못했다고 알립니다.
그런 파일은 직접 변환 창이나 Finder 서비스 메뉴에서 변환하세요.

**보장하지 못하는 것.** 위의 약속이 닿지 않는 곳이 하나 있습니다. 그런 볼륨의 이름을 다룰 때는 앱도 그 창의 **세부 정보**에서
이것을 알립니다.

- **합친 이름과 분해된 이름을 서로 다른 이름으로 다루는 볼륨** — 대개 `nfc` 없이 연결한 NFS 공유 폴더입니다.
  `RENAME_EXCL`이 없어 확인과 이름 바꾸기가 두 번의 호출입니다. 그 사이의 아주 짧은 순간에 다른 프로그램이나 다른 컴퓨터가 바로
  그 이름으로 파일을 만들면 그 파일은 덮어써집니다. 볼륨이 돕지 않는 한 이 틈은 없앨 수 없습니다. 다른 프로그램이나 기기가 그
  폴더에 파일을 만들고 있지 않을 때 변환하면 일어나지 않습니다
- **그런 볼륨에 있는, 내려받은 파일의 표시.** 거기서 이름을 합치면 표시를 되돌려 놓을 수 없습니다. 그래서 나중에 그 파일을
  다른 곳에서 열 때 확인을 거치지 않습니다

## macOS와 웹

앱은 디스크의 이름을 그 자리에서 바꿉니다. 앱을 깔 수 없거나 깔고 싶지 않을 때는, 같은 규칙으로
브라우저에서 고치는 웹판을 [hobbyworker.me](https://hobbyworker.me/ko/services/jamomoa/)에서 씁니다.

| 저장소 | GitHub |
|---|---|
| **JamoMoaApple**<br><img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0A84FF?logo=apple&logoColor=white"> <img alt="Universal: Apple Silicon + Intel" src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-5E5CE6"> <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white"> <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"> | [github.com/hobbyworker/JamoMoaApple](https://github.com/hobbyworker/JamoMoaApple) |
| **JamoMoaWeb**<br><img alt="Web Component" src="https://img.shields.io/badge/Web%20Component-custom%20element-29ABE2?logo=webcomponentsdotorg&logoColor=white"> <img alt="TypeScript 6" src="https://img.shields.io/badge/TypeScript-6-3178C6?logo=typescript&logoColor=white"> <img alt="Svelte 5" src="https://img.shields.io/badge/Svelte-5-FF3E00?logo=svelte&logoColor=white"> <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"> | [github.com/hobbyworker/JamoMoaWeb](https://github.com/hobbyworker/JamoMoaWeb) |

## 다운로드

[Releases](https://github.com/hobbyworker/JamoMoaApple/releases/latest)에서 DMG를 내려받아 열고 **자모모아**를
응용 프로그램으로 끌어다 놓습니다. 업데이트는 앱이 스스로 확인합니다.

## 요구 사항

- macOS 14.0 (Sonoma) 이상, Apple Silicon · Intel
- App Sandbox 안에서 돕니다 — 끌어다 놓거나 직접 고른 항목에만 손댑니다

## 빌드

```sh
make build       # 앱
make test        # 층의 시험 — 앱을 띄우지 않는다
make app-test    # 앱 안에서만 되는 시험 — 앱을 잠깐 띄운다
make check       # 층의 경계 · 프로젝트 파일 · 샌드박스 · 카탈로그 — 빌드한 다음에
```

서명과 이름 설정은 저장소에 없습니다. 첫 빌드 전에 예시를 복사해 Apple Developer 팀 ID,
앱 이름, 번들 ID를 채우세요. 그 파일이 없으면 빌드가
`Unable to open base configuration reference file ... Signing.xcconfig`에서 멈춥니다.

```sh
cp Signing.xcconfig.example Signing.xcconfig
```

사이트 주소와 저작권 줄은 선택입니다. 비워 두면 사이트 링크 · 저작권 줄이 없는 빌드가 됩니다.
아이콘 그림이 없으면 앱은 시스템 기본 아이콘을, 메뉴 막대는 시스템 기호를 씁니다.

Xcode가 프로젝트를 열면 공유 스킴(`JamoMoa.xcodeproj/xcshareddata/xcschemes/`) 안의 제품
이름을 여러분의 것으로 다시 씁니다. 그런 것이고, 커밋할 필요는 없습니다.

## 구조

규칙은 로컬 Swift 패키지의 모듈에 있습니다. 의존은 안쪽으로만 향하고, 바깥을 향하는 층은
컴파일되지 않습니다.

```
Packages/JamoMoaKit/
├── Sources/Domain/          정규화 계획과 실행, 자동 폴더 · 설정 옮기기의 규칙, 뷰모델이 부르는 유스케이스, 시스템에 닿는 일마다의 프로토콜 — Foundation만
├── Sources/DataLayer/       그 프로토콜의 macOS 구현 — POSIX 파일 시스템(getattrlist · readdir · rename) · FSEvents · 보안 범위 북마크와 접근 · 설정과 그 이름 · 설정 파일 · 파일 정보 · 복사 · zip 만들기 · 클립보드 · Finder · 로그인 항목과 Dock · 전역 단축키
├── Sources/Presentation/    뷰모델과 화면이 그리는 값, 앱의 사실(AppInfo) — 문구도 SwiftUI도 없다
└── Tests/                   Domain · DataLayer · Presentation의 시험 (Swift Testing) — 디스크와 시스템 대신 시험 대역, DataLayer는 임시 폴더에서
JamoMoa/
├── App/                     앱 셸 · 컴포지션 루트 · 서비스 · 단축어 · 전역 단축키
├── Views/                   SwiftUI — 목록 창 · 자동 폴더 창 · 설정 창 · 메뉴 막대 · 알림 배너. 값을 문구로 옮기는 Names.swift. Settings/BrandComposition.swift는 다른 빌드가 더할 설정 탭과 메뉴 · 설정의 줄 — 여기에는 없다
└── Resources/               문자열 카탈로그 · 에셋 · 오픈소스 라이선스 원문
PackageTranslations/         패키지에 번역이 없는 문자열 — 빌드한 앱 안의 그 패키지 번들에 넣는다
JamoMoaTests/                앱 안에서만 되는 시험 — 살아 있는 메뉴의 ⌘Q
scripts/check_layers.py      층 — 층마다 들일 수 있는 것과 부르면 안 되는 것(architecture-rules.json), 층의 자리(architecture.json), 규칙이 서지 않는 곳과 그 까닭(architecture-exceptions.json)
scripts/check.py             컴파일러가 못 막는 선, 층 포함 (make check)
```

의존은 `Package.swift`가 정합니다 — DataLayer → Domain ← Presentation.
앱 타깃은 모듈을 다 링크하지만 Domain · DataLayer를 import 하는
파일은 `App/CompositionRoot.swift` 하나이고, 화면과 다른 진입점(서비스 · 단축어)은 Presentation만
봅니다. 뷰모델은 Domain의 유스케이스를 부르고, 데이터 층이 구현하는 프로토콜은 쥐지 않습니다.
의존성은 — 시계 · 사용자의 언어 · 앱의 사실까지 — 컴포지션 루트가 만들어 넘겨줍니다. 모듈 그래프로는
그을 수 없는 선은 `scripts/check_layers.py`가 지킵니다. 빌드 없이 혼자서도, `make check` 안에서도
돕니다 — import(Domain은 Foundation만, Presentation은 Domain · Foundation · Observation만, 앱은
컴포지션 루트 말고는 Presentation만)에 더해 부르는 API 까지: Domain · Presentation은 파일 · 설정을
읽고 쓰지 않고, 사용자에게 보이는 문구를 만들지 않고, 시계와 사용자의 언어를 스스로 읽지 않습니다.
화면은 시스템 서비스를 부르지 않고, 자기 화면 상태 말고는 설정을 직접 저장하지 않습니다. 규칙이 서지
않는 곳은 `architecture-exceptions.json`이 자리와 까닭을 적습니다.

파일 이름은 `URL` · `FileManager`를 거치지 않습니다 — 둘 다 경로를 NFD로 풀어 버리므로,
읽기는 디스크의 바이트를 그대로 돌려주는 `getattrlist` · `readdir`로, 쓰기는 `rename(2)` 계열로
합니다.

Swift 6 엄격한 동시성에서 경고 0이 기준이고, 패키지와 앱 타깃은 경고를 에러로 빌드합니다. 경고는
끄지 않고 고칩니다.

## 쓴 것

- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) — 전역 단축키
