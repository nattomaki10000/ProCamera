# Pro Camera（仮）

一眼レフのようなマニュアル撮影（シャッタースピード・ISO）と、
撮影後に「あり／なし」やデザインを切り替えて書き出せる
非破壊タイムスタンプを両立した iPhone 専用カメラアプリ。

- 対応OS: iOS 16.0 以降
- 開発環境: Mac / Xcode 14 以降（CI は Xcode 16.4） / Swift / SwiftUI / AVFoundation
- 画面は縦持ち固定（v0.2）

## 動かし方

1. Mac で `ProCamera.xcodeproj` を開く
2. ターゲット `ProCamera` の Signing & Capabilities で
   自分の Team を選び、Bundle Identifier を自分のものに変更する
   （初期値: `com.nattomaki10000.ProCamera`）
3. 実機 iPhone を接続して Run する
   - シミュレーターにはカメラがないため、撮影機能は実機必須
   - 初回起動時にカメラ許可、初回保存時に写真ライブラリ追加の許可を求められる

## 実装済み（v0.2）

### フェーズ1（コア）
- シャッタースピード手動調整（標準段数スライダー、機種の上限・下限に自動対応）
- ISO感度手動調整（同上）
- AE（自動露出）復帰ボタン、現在の M / AE 表示
- 非破壊タイムスタンプ
  - 撮影直後は元画像とメタデータ（日時・SS・ISO・レンズ）を分けて保持
  - プレビュー画面でスタンプあり／なしをリアルタイム切り替え
  - 「あり」で保存したときだけ `UIGraphicsImageRenderer` で焼き込んで保存
- タップでフォーカス（手動露出中は露出ポイントで上書きしない）
- 撮影画面でのスタンプ仮表示（現在時刻・SS・ISO）

### フェーズ2（先行実装分）
- レンズ切り替え（超広角 0.5x / 広角 1x / 望遠。搭載機種のみ表示）
- グリッド線（三分割・黄金比・なし）
- デジタル水準器（CoreMotion、水平時に緑）
- スタンプのカスタマイズ
  - 印字項目 ON/OFF（日時・SS・ISO・レンズ）
  - スタイル（クラシックフィルム風オレンジ発光 / 白文字＋黒フチ）
  - 配置（右下 / 左下）

### フェーズ3（プロ向け）
プレビュー基盤を `AVCaptureVideoDataOutput` のフレーム加工方式
（Metal / Core Image 描画）に移行した上で実装。

- マニュアルフォーカス（レンズ位置スライダー）＋
  フォーカスピーキング（輪郭検出を赤く重ねる。MF 有効時に自動ON）
- ホワイトバランス手動調整（2500K〜8000K、ゲイン上限で自動クランプ）
- RAW / Apple ProRAW 撮影（対応機種のみ選択可）
  - RAW は DNG＋JPEG の両方を受け取り、スタンプは JPEG 側にだけ焼き込む
  - 保存時は DNG を本体、JPEG を代替リソースとして1アセットにまとめる
- リアルタイム・ヒストグラム（輝度64ビン、間引きサンプリングで約4fps更新）
- 消音シャッター（ビデオフレーム取得方式。音は鳴らないが解像度は
  ビデオフレーム相当になり、RAW は使えない）
  - **デフォルトで無音ON**。撮影画面右上の設定（歯車）から変更でき、
    設定は次回起動時も保持される
- 純正カメラ風UI
  - 上部: フラッシュON/OFF（左）、M/AE・SS/ISO表示、グリッド、設定（右）
  - 下部: 左下に撮った写真のサムネイル（タップでアプリ内ギャラリー）、
    中央シャッター、右下にインカメ切り替え、シャッター上にレンズボタン
  - 上から下スワイプでISO・SSなどの調整パネルを表示、
    下から上スワイプ（またはハンドルタップ）で消す
  - フラッシュは通常撮影ではストロボ、無音時はトーチを短時間点灯
- 設定画面（右上の歯車ボタン）
  - 撮影後にプレビューするか（OFFならそのまま保存）
  - 保存先（カメラロール / アプリ内）。アプリ内写真はギャラリーから
    カメラロールへ保存・削除もできる
  - アクセントカラー（カラーピッカー＋プリセット色）
  - 無音シャッターのON/OFF
  - タイムスタンプの形式を自由入力（例: `YYYY/MM/DD hh:mm:ss`。
    YYYY=年、MM=月、DD=日、HH=時24h、hh=時12h、mm=分、ss=秒。
    プリセットのチップからも選べる）
  - タイムスタンプのカラーとフォント（等幅／丸ゴシック／セリフ／ゴシック）
  - いずれも仮表示と焼き込みの両方に反映され、次回起動時も保持される

技術的な注意点は `SPEC_NOTES.md` を参照。

## GitHub Actions でビルド確認

`.github/workflows/ios-build.yml` を同梱。
リポジトリのルートにこのフォルダの中身を置いて push すると、
macOS ランナー上で署名なしシミュレーター向けビルドが走り、
コンパイル確認と `.app`（シミュレーター用）のアーティファクト保存を行う。
共有スキーム `ProCamera.xcscheme` も同梱済み。

## IPA ビルド

`.github/workflows/ios-ipa.yml` を同梱。
Actions タブから手動実行（workflow_dispatch）するか、`v*` タグを
push すると IPA をビルドしてアーティファクトに保存する。

### unsigned モード（既定・アカウント不要）

署名なし IPA（`ProCamera-unsigned.ipa`）を作る。
そのままでは実機にインストールできないが、AltStore / SideStore 等で
再署名して入れる用途に使える。

### signed モード（実機インストール / TestFlight 用）

手動実行時に mode=signed を選ぶ。事前にリポジトリの
Settings → Secrets and variables → Actions へ以下を登録する。

| Secret | 内容 |
| --- | --- |
| `BUILD_CERTIFICATE_BASE64` | 署名証明書（.p12）を base64 化した文字列 |
| `P12_PASSWORD` | .p12 のパスワード |
| `BUILD_PROVISION_PROFILE_BASE64` | プロビジョニングプロファイル（.mobileprovision）を base64 化した文字列 |
| `KEYCHAIN_PASSWORD` | CI 上で一時キーチェーンを作るための任意のパスワード |
| `APPLE_TEAM_ID` | Apple Developer の Team ID |

base64 化は Mac で次のように行う。

```sh
base64 -i certificate.p12 | pbcopy
base64 -i profile.mobileprovision | pbcopy
```

注意点:

- Bundle Identifier（手動実行時の入力欄）はプロファイルの
  App ID と一致させること
- export_method は用途に合わせる
  （development: 開発用 / ad-hoc: 登録済み端末への配布 /
  app-store-connect: TestFlight・App Store 提出用）
- 証明書の種類（Apple Development / Apple Distribution）と
  export_method が合っていないと書き出しで失敗する

## ファイル構成

```
ProCamera/
├── ProCameraApp.swift   アプリ入口
├── ContentView.swift         撮影画面
├── PreviewExportView.swift   プレビュー・書き出し画面
├── CameraManager.swift       セッション・手動制御・RAW・ピーキング・ヒストグラム
├── CameraPreviewView.swift   Metal プレビュー描画の SwiftUI 橋渡し
├── LevelManager.swift        水準器（CoreMotion）
├── Models.swift              CapturedPhotoData / StampSettings など
├── StampRenderer.swift       スタンプ焼き込み・写真ライブラリ保存
└── Assets.xcassets           アプリアイコン（絞り羽根＋日付スタンプ）・アクセントカラー
```

## 権限について

- `NSCameraUsageDescription`: 設定済み
- `NSPhotoLibraryAddUsageDescription`: 設定済み
- `NSLocationWhenInUseUsageDescription`: **意図的に未設定**。
  現在の仕様では位置情報を印字・保存しないため、使わない権限を
  宣言すると App Store 審査で説明を求められる。
  撮影場所スタンプを実装するタイミングで追加する。


## 2026-12-16 更新

- シャッタースピード最大5秒。機種の最大露出時間（多くは1秒前後）を超える分は、
  フレームを平均化して重ねる長時間露光スタッキングで実現（無音、RAW不可、
  撮影中は進捗表示）。
- 撮影比率を選択可能（フル / 3:4 / 1:1 / 9:16）。調整パネルの「比率」または
  設定画面から変更でき、撮影画面にクロップ範囲ガイドを表示。JPEGは中央クロップ、
  DNGは無加工のまま。
- 設定・ギャラリー・写真詳細は下から出るシートではなく全画面表示。
- ギャラリーのサムネイルが重なる問題と、数字が大きいときに文字が改行する問題を修正。
