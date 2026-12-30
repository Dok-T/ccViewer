# CryptCloudViewer
iOSアプリ"CryptCloudViewer"のソースコードのレポジトリです。

アプリはこちらからダウンロードできます。
https://itunes.apple.com/jp/app/cryptcloudviewer/id1458528598

## 説明
暗号化したまま閲覧できるクラウドビューワです。端末のフォルダに加えて、クラウドストレージ: Google Drive, Dropbox, OneDrive, pCloud, Filen.io, Drime, S3, WebDAV, SFTP, Samba、暗号化: rclone, CarotDAV, Cryptomator, gocryptfs に対応しています。iPhoneで再生できるメディアファイルの他、ソフトウエアデコードによりmpeg2等の動画も再生できます。クラウドストレージのファイルを編集することも可能です(アップロード、フォルダ作成、リネーム、移動、削除)。また、端末で自動的にエンコードを行い、Chromecastでデバイスに送信することが可能です。

Ver 1.4.0より、Chromecastをサポートしました。

Ver 2.0.0より、サポートOSをiOS26以降にしました。設定でONにすることにより、バックグラウンドでダウンロード、アップロード、キャストが可能になりました。

## 端末に保存されるもの
ファイルの復号はメモリ上で行います。端末のストレージに書き込まれるのは次のものです。

- ファイルの一覧(復号したファイル名、サイズ、日付)。アプリのデータベースに保存され、バックアップには含まれません。
- ネットワークキャッシュ。サービスから受信したデータをそのまま保存するため、暗号化フォルダのファイルは暗号化されたままです。
- 一時ファイル。共有、ドラッグ、他の場所へのコピー、キャスト、アップロードするファイルと、アーカイブから展開した16 MiBを超えるファイル。

サムネイルは暗号化して保存され、鍵はキーチェーンにあります。その他のデータはiOSの標準の保護を受けます。パスコードを設定している場合、再起動後に最初にロックを解除するまで読み取れません。

## ショートカット
「ショートカット」アプリで、このアプリの「ファイルを保存」アクションを使えます。ファイルを場所のフォルダにアップロードし、ないフォルダは作成し、既存のファイルは上書きしません。保存できないファイルがあるとエラーになるため、続けて元のファイルを削除するショートカットでも、すべて保存できたときだけ削除されます。オートメーションと組み合わせると、新しい写真をバックアップできます（「写真を検索」のあとに「ファイルを保存」、フォルダは例えば`Photos/2026/12`）。アプリにロックを設定している場合、場所の一覧は表示されないため、名前を入力してください。

## video
[![YouTube](https://img.youtube.com/vi/sCPPcoqAR3g/maxresdefault.jpg)](https://www.youtube.com/watch?v=sCPPcoqAR3g)


## コンパイル方法
これまでにセットアップしていない場合は、次のコマンドで実行環境を準備します。

### submoduleの準備
cloneする際に、`git clone --recursive`しなかった場合は、次の手順でsubmodleを準備します。
```bash
cd ccViewer
git submodule update --init --recursive
```
依存モジュールのコンパイルを行います。
```bash
cd library
./build.sh
```

### 依存パッケージの準備

```bash
./chromecast.sh
cd work
./clone.sh
./apply_patch.sh
./build.sh
```

### Xcodeでのコンパイル
1. workspace "CryptCloudViewer.xcworkspace" を開きます。
2. scheme "CryptCloudViewer" を選択し build します。

実際に使用したい場合は、以下のファイルを修正し、
- RemoteCloud/RemoteCloud/Secret.swift
- CryptCloudViewer/CryptCloudViewer/Secret.xcconfig
- CryptCloudViewer/CryptCloudViewer/Secret.swift
あなた自身で取得した、それぞれのサービスでの client_id と secret に置き換えてください。

## App Storeを使わないインストール
GitHubのActionsページの「App build」が、実行のたびに署名なしのIPAを作成します。iPhone、iPad、AppleシリコンのMacで使えます。成功した最新の実行を開き、GitHubにサインインした状態で「Artifacts」から`ccViewer-<バージョン>-unsigned.ipa`をダウンロードしてください。保存期間は30日です。

このファイルは、サイドロード用のツールで自分のApple IDを使って署名する必要があります。例えば[Sideloadly](https://sideloadly.io/)（iPhone、iPad、AppleシリコンのMac）や[AltStore](https://altstore.io/)（iPhone、iPad）です。無料のApple IDの場合、アプリは7日ごとに署名し直す必要があり、1台の端末に入れられるのは3つまでです。

このファイルでは次の機能を使えません。

- Google Drive、Dropbox、OneDrive、pCloud、Drime、Chromecast。開発者のキーが必要で、このレポジトリには含まれていません。使うには、上の手順に従って自分のキーでビルドしてください。
- 再生位置とプレイリストのiCloud同期。開発者のiCloudコンテナが必要です。

## ヘルプ
https://lithium03.info/ios/ccViewer.ja.html (日本語)

## サポート・寄付

CryptCloudViewerがお役に立ちましたら、Bitcoinでの寄付をいただけると嬉しいです。

* **Lightning:** `movablebull37@walletofsatoshi.com`
* **Bitcoin (オンチェーン):** `bc1qxezwtsucq76g7g6he3xhu7fzvhtjat6kc239qd`
* **Bitcoin (BIP47 / PayNym):** `PM8TJiQPCXVznCx3vv1k37F1TVqBhixXFUkws9L7MaB44Yp7GqZ7sXEM5Gy8rypKfVDWTyUuiQMazmsYv3LgvQsVVWM3znSuu1MS4kR4G9YmW538iF31`

