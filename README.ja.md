# CryptCloudViewer
iOSアプリ"CryptCloudViewer"のソースコードのレポジトリです。

アプリはこちらからダウンロードできます。
https://itunes.apple.com/jp/app/cryptcloudviewer/id1458528598

## 説明
暗号化したまま閲覧できるクラウドビューワです。端末のフォルダに加えて、クラウドストレージ: Google Drive, Dropbox, OneDrive, pCloud, Filen.io, Drime, OpenDrive, S3, WebDAV, SFTP, Samba、読み取り専用: Webサーバーのファイル一覧(HTTP), インターネットアーカイブ、暗号化: rclone, CarotDAV, Cryptomator, gocryptfs に対応しています。rcloneのunionやchunkerのように、複数のフォルダを1つにまとめて表示したり、大きなファイルを分割してアップロードすることもできます。iPhoneで再生できるメディアファイルの他、ソフトウエアデコードによりmpeg2等の動画も再生できます。クラウドストレージのファイルを編集することも可能です(アップロード、フォルダ作成、リネーム、移動、削除)。また、端末で自動的にエンコードを行い、Chromecastでデバイスに送信することが可能です。

Ver 1.4.0より、Chromecastをサポートしました。

Ver 2.0.0より、サポートOSをiOS26以降にしました。設定でONにすることにより、バックグラウンドでダウンロード、アップロード、キャストが可能になりました。

## 端末に保存されるもの
ファイルの復号はメモリ上で行います。端末のストレージに書き込まれるのは次のものです。

- ファイルの一覧(ファイル名、サイズ、日付)。アプリのデータベースに保存され、バックアップには含まれません。暗号化フォルダの復号したファイル名は、キーチェーンにある鍵で暗号化して保存します。サイズと日付、および開いた書庫(zip、iso)の中のファイル名は暗号化されません。
- ネットワークキャッシュ。サービスから受信したデータをそのまま保存するため、暗号化フォルダのファイルは暗号化されたままです。
- 写真のバックアップは、保存した写真の一覧をファイル名とサイズとともに保持します。
- 一時ファイル。共有、ドラッグ、他の場所へのコピー、キャスト、アップロードするファイルと、アーカイブから展開した16 MiBを超えるファイル。

サムネイルは暗号化して保存され、鍵はキーチェーンにあります。その他のデータはiOSの標準の保護を受けます。パスコードを設定している場合、再起動後に最初にロックを解除するまで読み取れません。

## 写真と動画の情報
写真、動画、音声ファイルを長押しまたはスワイプして「情報」をタップすると、ファイル形式や、記録されているカメラ、日時、場所を確認できます。

## ショートカット
「ショートカット」アプリで、このアプリの「ファイルを保存」アクションを使えます。ファイルを場所のフォルダにアップロードし、ないフォルダは作成し、既存のファイルは上書きしません。保存できないファイルがあるとエラーになるため、続けて元のファイルを削除するショートカットでも、すべて保存できたときだけ削除されます。アプリにロックを設定している場合、場所の一覧は表示されないため、名前を入力してください。

「ファイルを一覧表示」はフォルダ内のファイル名を返し、「ファイルを取得」は次のアクションのためにファイルをダウンロードします。アプリにロックを設定している場合、この2つはアプリを開いてロックを解除している間だけ使えます。圧縮、展開、変換は「ショートカット」アプリ自体のアクションを「ファイルを取得」と「ファイルを保存」の間に入れてください。

## 写真のバックアップ
設定の「写真のバックアップ」で、デバイスの写真とビデオを任意の場所のフォルダに保存します。暗号化フォルダも使えます。アプリを開いている間と、iOSが許可したときにバックグラウンドで動作し、中断しても次のファイルから再開します。

- フォルダとファイル名には`{YYYY}`、`{MM}`、`{DD}`、`{hh}`、`{mm}`、`{ss}`（撮影日時）、`{device}`、`{name}`を使えます。ないフォルダは作成されます（例: `Photos/{YYYY}/{MM}/{DD}`）。iOSはアプリに「iPhone」という名前しか渡さないため、デバイス名は一度入力してください。
- オリジナルに加え、Live Photosの動画、RAWファイル、編集後の写真も別のファイルとして保存します。既存のファイルは置き換えません。
- 写真、ビデオ、開始日、ファイルの最大サイズ、Wi-Fiのみを選べます。
- 「空き容量を増やす」はデバイスから写真を削除します。先に、すべてのファイルが正しいサイズで場所にあることを確認し、このバックアップがアップロードしていないものは対象外にします。削除の前にiOSが確認し、写真は30日間「最近削除した項目」に残ります。iCloud写真を使っている場合は、iCloudと他のデバイスからも削除されます。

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

Google Drive、Dropbox、OneDrive、pCloud、Drime、Chromecastを使うには、それぞれのサービスで自分で取得したclient IDが必要です。`CryptCloudViewer/Secret.local.xcconfig`というファイルを作り、`CryptCloudViewer/CryptCloudViewer/Secret.xcconfig`にある名前に値を設定してください。例：

```
DROPBOX_CLIENT_ID = your_client_id
DROPBOX_CALLBACK_SCHEME = db-your_client_id
```

このファイルはgitの管理対象外です。他のファイルにキーを書くと、次のpushで公開されてしまうので書かないでください。

## App Storeを使わないインストール
pushのたびに、ビルドが成功すると署名なしのIPAを含むリリースが作成されます。iPhone、iPad、AppleシリコンのMacで使えます。Releasesページから`ccViewer-<バージョン>-unsigned.ipa`をダウンロードしてください。`master`以外のブランチから作成されたリリースは、プレリリースになります。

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

