<p align="center"><img src="../.github/icon.png" width="128" height="128" alt="濁点ピタッ"></p>

<h1 align="center">濁点ピタッ — macOSのファイル名を正規化</h1>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0A84FF?logo=apple&logoColor=white">
  <img alt="Universal: Apple Silicon + Intel" src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-5E5CE6">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="../LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"></a>
</p>

<p align="center"><a href="https://jamomoa.hobbyworker.me/ja/">ウェブサイト</a> · <a href="https://hobbyworker.me/ja/projects/jamomoa/">ブログ</a> · <a href="mailto:support@hobbyworker.me">お問い合わせ</a></p>

<p align="center"><a href="../README.md">English</a> · <a href="README.ko.md">한국어</a> · <b>日本語</b> · <a href="README.vi.md">Tiếng Việt</a></p>

macOSは、日本語のファイル名の濁点・半濁点を文字から切り離した形（NFD）で保存します。そのファイルを
ほかのOSやサービスに移すと、名前が崩れて見えたり、検索や並べ替えに引っかからなくなったりします。
濁点ピタッは、そうした名前を結合した形（NFC）に戻し、その場で名前を変えます。

先に見せて、あとで変えます。ドロップしても一覧ができるだけで、「結合」を押すまでディスクは何も
変わりません。日本語の濁点（が = か + U+3099）だけでなく、韓国語のハングル（한 = ㅎ + ㅏ + ㄴ）と
ベトナム語の声調記号（ế = e + U+0302 + U+0301）も同じように扱います。

このリポジトリのソースはMITライセンスです。配布しているアプリの一部 — アイコン、設定ウインドウの
タブ1つ、アップデート — は、ここには含まれていません。

## 機能

- **手動変換** — ファイルやフォルダをドロップすると中まで調べ、項目ごとに状態（分解済み・
  結合済み・通常）を付けた一覧を作ります。結合・分解されるのは、ボタンを押した行だけです
- **自動フォルダ** — 登録したフォルダに新しく入ってきたファイルを自動で結合します。フォルダは
  セキュリティスコープ付きブックマークで覚えるので、再起動しても続きます
- **圧縮** — Windowsでも名前が文字化けしないzipを作ります。zipの中の名前は結合した形で、UTF-8の印を付けて
  書き込みます。Windowsで使えない文字は`_`に置き換え、`.DS_Store`などは入れません。元のファイルは変わりません
- **Finderのサービス** — 右クリック ▸ サービスの「結合」「分解」「開く」「圧縮」
- **ショートカット** — ファイルを結合・ファイルを分解・テキストを結合・テキストを分解
- Finderのような一覧（列・並べ替え・複数選択）、行ごとに選べるクイックアクションのボタン、
  ウインドウ下部のクイックオプションバー
- ほかの項目を上書きしない名前の変更、互いを元に戻す結合と分解。読み取れなかった項目は、黙って
  落とさずに知らせます（→ [ファイルの扱い方](#ファイルの扱い方)）
- メニューバーアプリ、ログイン時に開く、Dockアイコンの表示切り替え、グローバルショートカット、
  設定の書き出し・読み込み・初期化、ライトとダーク、4つの言語（英語・韓国語・日本語・ベトナム語）

## ファイルの扱い方

濁点ピタッがディスク上で行うのは、名前の変更だけです。ファイルの中身を読んだり書き換えたりせず、削除も移動も
しません。圧縮は新しいzipを作るだけで、元のファイルは変わりません。

- **ほかの項目を上書きしません。** 変更後の名前をほかの項目がすでに使っているときは、その名前の変更だけが失敗し、
  どちらの項目もそのまま残ります。APFSでは確認と名前の変更が1回の呼び出し（`renamex_np`の`RENAME_EXCL`）で、
  その呼び出しがないボリュームでは、先に確認してから変更します
- **結合と分解は互いを元に戻します。** 標準の正規化（NFC・NFD）は一部の文字を別の文字に置き換えてしまい、そうなると
  元には戻せません — 人名に使われる旧字体の漢字（互換漢字）やオーム記号（Ω）などです。濁点ピタッはそうした文字には
  手を付けず、名前の残りの部分だけを結合・分解します
- **ダウンロードしたファイルは、名前を変えたあとも、初めて開くときに確認されます。** macOSはインターネットから入手した
  ファイルに印を付けますが、このようなアプリが名前を変えると印は消えます。濁点ピタッは印を元に戻します。ただし、
  その後は入手元のアプリとしてJamoMoaと記録されます。自分で書いたスクリプトのように印のなかったファイルには
  付きません
- **読み取れなかった項目は、黙って落とさずに知らせます**

### Macのディスク以外のボリューム

名前をどの形式で保存するかを、ボリュームの側が決める場合があります。そうしたボリュームの名前を扱うときにだけ、
そのウインドウで知らせます。

| ボリューム | macOSでの名前の扱い | 濁点ピタッの動作 |
|---|---|---|
| APFS | 書き込んだとおり | 結合・分解 |
| exFAT・FAT（USBメモリ・SDカード）、SMB共有フォルダ（NAS）、UDF | 常に結合した形式で保存し、分解した形式で表示します | このMacから入れたファイルの名前は、すでに結合した形式です。結合は、名前を結合した形式で保存し直します（すでに結合されている名前は変わりません）。分解はできず、自動フォルダは名前をそのままにします |
| Mac OS拡張（HFS+） | 常に分解した形式で保存します | 結合できません。Macのディスクにコピーすれば、コピーの名前は結合できます |
| NFS共有フォルダ | 書き込んだとおりに保存し、結合した名前と分解した名前を別々の名前として扱います | 下記 |
| そのほかの種類 — 他社のNTFSドライバ（Paragon・Tuxera）・FUSE・WebDAV | ボリュームによって違います。結合した名前と分解した名前が同じファイルを指すボリュームのなかには、名前の形式を変えただけでそのファイルを消してしまうものがあります | 名前をそのままにします（下記） |

**ほかの機器がexFAT・FAT・SMBに分解した形式で保存した名前。** macOS 27では、exFATのそうした名前は、結合すると結合した
形式で保存し直されます。ほかのMacのディスクを共有したフォルダでも同じです。FATとほとんどのSMB共有フォルダ
（NAS・Windows）では、このMacからその名前にたどり着けないため、結合は失敗します。2つの形式を同じ名前として扱うNASと、
macOS 26以前のexFATでは、結合済みと表示されても、分解されたまま残っていることがあります。そのような名前は、Windowsで、またはそのボリュームが
つながっている機器で変更してください。

**NFS共有フォルダ。** macOSは、NFSではファイルを分解した名前で探します。そのため名前を結合すると、ファイルはそのまま
残り、WindowsやLinuxでは名前が正しく読めますが、このMacのFinderには表示されないことがあり、表示されてもFinderや
ほとんどのアプリでは開けません。手動変換ウインドウは結合の前にこのことを知らせ、自動フォルダ・Finderのサービス・
ショートカットは、そうした名前を結合せずに残します。名前を結合したファイルが入っているフォルダを手動変換ウインドウに入れ、
そこで名前を分解すれば、また開けるようになります。共有フォルダを`nfc`マウントオプションで接続すると
（`mount -o nfc`。常にそうするには`/etc/nfs.conf`に`nfs.client.mount.options = nfc` — `man mount_nfs`を参照）、
macOSが名前を結合した形式で送るようになり、名前を結合したファイルがこのMacでも開けます。ただし、その場合はサーバに
分解した形式で保存されている名前がこのMacに表示されなくなるので、そのように接続する前に結合しておいてください。

**そのほかのボリューム。** 結合した名前と分解した名前が同じファイルを指すボリュームでは、形式を変えることは、ファイルを
自分自身の上に移すことになり、そのときファイルを消してしまうボリュームがあります。rcloneで接続したサーバは
FUSE-T 1.2.9でもmacFUSE 5.5.0でもそうで、macOS 14.0のexFAT・FATディスクもそうでした。ボリュームの種類だけではどちらになるか分からないため、
実測していない種類のボリュームでは名前の形式を変更せず、そのウインドウでそのことを知らせます。そこにある名前を結合するには、
そのボリュームがつながっている機器で名前を変更するか、ファイルをMacのディスクに移して名前を結合してから戻してください。
2つの形式を別々の名前として扱うボリュームは、NFS共有フォルダと同じように扱います。

**ショートカットが渡せないファイル。** ショートカットアプリは、一部のファイルをアプリに渡せません。
macOS 27.3では、名前がすでに結合済みのファイル、名前が結合済みのフォルダの中のファイル、NFSのファイルがそうでした。
27.2では、exFATのファイルもそうでした。その場合、アクションはファイルを受け取れなかったと知らせます。
そのようなファイルは、手動変換ウインドウかFinderのサービスメニューで変換してください。

**保証できないこと。** 上の約束が届かない場合が1つあります。そうしたボリュームの名前を扱うときは、アプリもその
ウインドウの**詳細**でこのことを知らせます。

- **結合した名前と分解した名前を別々の名前として扱うボリューム** — たいていは`nfc`なしで接続したNFS共有フォルダです。
  `RENAME_EXCL`がないため、確認と名前の変更が2回の呼び出しになります。そのごく短い間に、ほかのプログラムやほかの
  コンピュータがちょうどその名前でファイルを作ると、そのファイルは上書きされます。ボリュームの助けがないかぎり、
  このすき間はなくせません。ほかのプログラムや機器がそのフォルダにファイルを作っていないときに変換すれば起こりません
- **そうしたボリュームにある、ダウンロードしたファイルの印。** そこで名前を結合すると、印を元に戻せません。そのため、
  あとでほかの場所で開くときに確認されません

## macOSとウェブ

アプリはディスク上の名前をその場で変えます。アプリをインストールできないとき、したくないときは、
同じ規則でブラウザの中で直すウェブ版を[hobbyworker.me](https://hobbyworker.me/ja/services/jamomoa/)で使えます。

| リポジトリ | GitHub |
|---|---|
| **JamoMoaApple**<br><img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0A84FF?logo=apple&logoColor=white"> <img alt="Universal: Apple Silicon + Intel" src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-5E5CE6"> <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white"> <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"> | [github.com/hobbyworker/JamoMoaApple](https://github.com/hobbyworker/JamoMoaApple) |
| **JamoMoaWeb**<br><img alt="Web Component" src="https://img.shields.io/badge/Web%20Component-custom%20element-29ABE2?logo=webcomponentsdotorg&logoColor=white"> <img alt="TypeScript 6" src="https://img.shields.io/badge/TypeScript-6-3178C6?logo=typescript&logoColor=white"> <img alt="Svelte 5" src="https://img.shields.io/badge/Svelte-5-FF3E00?logo=svelte&logoColor=white"> <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"> | [github.com/hobbyworker/JamoMoaWeb](https://github.com/hobbyworker/JamoMoaWeb) |

## ダウンロード

[Releases](https://github.com/hobbyworker/JamoMoaApple/releases/latest)からDMGをダウンロードして開き、
**濁点ピタッ**を「アプリケーション」にドラッグします。アップデートはアプリが自分で確認します。

## 動作条件

- macOS 14.0（Sonoma）以降、Apple Silicon・Intel
- App Sandboxの中で動きます。触れるのは、ドロップしたものと自分で選んだものだけです

## ビルド

```sh
make build       # アプリ
make test        # レイヤーのテスト — アプリは起動しない
make app-test    # アプリの中でしかできないテスト — アプリが少しの間起動する
make check       # レイヤーの境界・プロジェクトファイル・サンドボックス・カタログ — ビルドのあとで
```

署名と識別子の設定はリポジトリにありません。最初のビルドの前に見本をコピーし、Apple Developerの
チームID、ビルドの名前、自分のバンドルIDを書き入れてください。このファイルがないと、ビルドは
`Unable to open base configuration reference file ... Signing.xcconfig`で止まります。

```sh
cp Signing.xcconfig.example Signing.xcconfig
```

サイトのアドレスと著作権の行は任意です。空のままなら、サイトへのリンクも著作権の行もないビルドに
なります。アイコンの画像がなければ、アプリはシステムの標準アイコンを、メニューバーはシステムの
シンボルを使います。

Xcodeでプロジェクトを開くと、共有スキーム（`JamoMoa.xcodeproj/xcshareddata/xcschemes/`）の中の
製品名があなたのものに書き換わります。これは正常な動作で、コミットする必要はありません。

## 構成

規則はローカルのSwiftパッケージのモジュールに置いています。依存は内側だけを向き、外側を向く
レイヤーはコンパイルできません。

```
Packages/JamoMoaKit/
├── Sources/Domain/          正規化の計画と実行、自動フォルダと設定の移行の規則、ビューモデルが呼ぶユースケース、システムに触れることごとのプロトコル（Foundationのみ）
├── Sources/DataLayer/       そのプロトコルのmacOSでの実装 — POSIXファイルシステム（getattrlist・readdir・rename）・FSEvents・セキュリティスコープ付きブックマークとアクセス・設定とその名前と設定ファイル・ファイル情報・コピー・zipの作成・ペーストボード・Finder・ログイン項目とDock・グローバルショートカット
├── Sources/Presentation/    ビューモデルと画面が描く値、アプリの事実（AppInfo） — 文言もSwiftUIもない
└── Tests/                   Domain・DataLayer・Presentationのテスト（Swift Testing） — ディスクとシステムの代わりに代役を使い、DataLayerは一時フォルダで動く
JamoMoa/
├── App/                     アプリの外枠、コンポジションルート、サービス、ショートカット、グローバルショートカット
├── Views/                   SwiftUI — 一覧のウインドウ、自動フォルダのウインドウ、設定ウインドウ、メニューバー、通知のバナー。値を文言にするNames.swift。Settings/BrandComposition.swiftは別のビルドが足すもの（設定のタブ、メニューと設定の行） — ここにはない
└── Resources/               文字列カタログ、アセット、オープンソースライセンスの原文
PackageTranslations/         パッケージに訳のない文字列 — ビルドしたアプリの中の、そのパッケージのバンドルに入れる
JamoMoaTests/                アプリの中でしかできないテスト — 実際のメニューでの⌘Q
scripts/check_layers.py      レイヤー — それぞれが読み込めるものと呼べるもの（architecture-rules.json）、その場所（architecture.json）、規則が成り立たない場所とその理由（architecture-exceptions.json）
scripts/check.py             コンパイラでは守れないこと、レイヤーを含む（make check）
```

依存は`Package.swift`が決めます — DataLayer → Domain ← Presentation。アプリのターゲットはすべてを
リンクしますが、DomainとDataLayerを読み込むのは`App/CompositionRoot.swift`だけです。画面とほかの
入り口（サービス、ショートカット）はPresentationだけを見て、ビューモデルはDomainのユースケースを
呼び、データ層が実装するプロトコルは持ちません。時計、ユーザーの言語、アプリの事実まで含めて、
依存はコンポジションルートが作って渡します。モジュールの依存関係では引けない線は
`scripts/check_layers.py`が守ります。ビルドせずに単独でも、`make check`の中でも動き、読み込み
（DomainはFoundationだけ、PresentationはDomain・Foundation・Observationだけ、アプリはコンポジション
ルート以外ではPresentationだけ）に加えて、呼び出しも調べます。DomainとPresentationはファイルや設定を
読み書きせず、ユーザーに見せる文言を作らず、時計やユーザーの言語を自分で読みません。画面はシステムの
サービスを呼ばず、自分の表示状態のほかに設定を保存しません。規則が成り立たない場所は、
`architecture-exceptions.json`がその場所と理由を挙げています。

ファイル名は`URL`や`FileManager`を通しません。どちらもパスをNFDに分解してしまうからです。読み取りには
ディスク上のバイトをそのまま返す`getattrlist`と`readdir`を、書き込みには`rename(2)`の仲間を使います。

Swift 6の厳格な並行性チェックで警告ゼロが基準で、パッケージもアプリのターゲットも警告をエラーとして
ビルドします。警告は消さずに、直します。

## 使用しているもの

- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) — グローバルショートカット
