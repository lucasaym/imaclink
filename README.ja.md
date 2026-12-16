<p align="center"><img src="docs/AppIcon.png" width="160" alt="iMacLink のアイコン"></p>

# iMacLink

> 🧟 フランケンシュタイン流：**MacBook が頭脳**、**iMac が体**。

古い iMac（5K など）を、新しい Mac の**有線外部ディスプレイ**として使うためのアプリです。RetinaRelay や Luna Display と同じ発想で作られています。iMac のキーボードとマウスで Mac を操作することもできるので、MacBook を閉じれば iMac が本格的な作業環境になります。

作者：Lucas Aymard · バージョン 0.5.1 · 無保証のプロトタイプ · 18 言語対応（既定は英語）

🇬🇧 [English](README.md) · 🇫🇷 [Français](README.fr.md) · 🇩🇪 [Deutsch](README.de.md) · 🇪🇸 [Español](README.es.md) · 🇮🇹 [Italiano](README.it.md) · 🇧🇷 [Português](README.pt-BR.md) · 🇯🇵 **日本語** · 🇨🇳 [简体中文](README.zh-Hans.md)

## 機能

- **拡張表示またはミラーリング**：Mac 上に仮想ディスプレイ「iMac 5K」（2560×1440 @2x）を作り、iMac に全画面で表示します。配置（左・右・上・下）とディスプレイ名は変更できます。
- **画質の自動調整**：BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps の中から、接続が処理できる段階を自動で選びます。手動で固定することもできます。送るのは変化した 64×64 のタイルだけです。
- **低遅延**：iMac の GPU が BC7/BC1 ブロックをそのまま読むため、デコードは不要です。ポインタは画像に含めず、位置だけを 250 Hz で送り、iMac 側で描画します。
- **サウンド**：Mac の音を iMac のスピーカーで再生します。ドライバのインストールは不要です（Core Audio タップ、macOS 14.2 以降）。Mac の音量も反映されます。
- **iMac のキーボードとマウス → Mac**：ポインタ、クリック、トラックパッドや Magic Mouse のなめらかなスクロール、キーボードと修飾キー。
- **Mac から iMac を設定**：明るさ、スリープ、サウンド、ログイン時の起動、推奨の省エネ設定など。iMac にキーボードは要りません。
- **電源管理**（caffeinate や Amphetamine と同様）：Mac をスリープさせない、Mac の画面をつけたままにする、MacBook のクラムシェルモード（後述）。
- **確実な再接続**：スリープ後、Mac はまず前回のアドレスに再接続し（約 1 秒）、次に Bonjour を使います。途切れかけた接続は 4 秒以内に検出します。iMac は Ethernet 経由で起こせます（Wake-on-LAN）。
- **有線が基本**：Thunderbolt ブリッジまたは Ethernet。Wi-Fi をケーブルと取り違えることはなく、既定ではオフです。
- **18 言語**：🇬🇧 🇫🇷 🇩🇪 🇪🇸 🇮🇹 🇧🇷 🇳🇱 🇵🇱 🇹🇷 🇷🇺 🇸🇦（右から左）🇮🇳 🇧🇩 🇮🇩 🇯🇵 🇰🇷 🇨🇳 🇹🇼。iMac は Mac の言語に合わせます。
- **診断**：リアルタイムの統計、両側のログ、ワンクリックの診断情報書き出し。

## 仕組み

```
 Main Mac (Host)                                          iMac (Viewer)
 ───────────────                                          ─────────────
 Virtual display "iMac 5K" 2560×1440 @2x                  Full-screen window
        │ ScreenCaptureKit (BGRA 5120×2880)                      ▲
        ▼                                                        │ Metal: BC7/BC1 read as-is
 Quality rung chosen automatically:                              │ by the GPU, HEVC decoded in hardware
   BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps            │
        │ 64×64 tile diff + LZ4 (BC)                             │
        ▼                                                        │
 TCP over Thunderbolt Bridge / Ethernet ────────────────────────►┘
 Separate control channel: cursor 250 Hz, ping 60 Hz, sound, volume, display sleep,
 iMac settings driven from the Mac, iMac keyboard and mouse → Mac
```

Mac は毎秒、接続が追いついているか（取りこぼしたフレーム、往復時間）を確認します。苦しいときは一段下げ、測定した帯域に上の段が収まるようになれば戻します。行ったり来たりしないよう、間に待ち時間を置きます。30 秒保てた段は接続ごとに記憶され、次回の接続で再利用されます。

## インストール

1. [最新リリース](https://github.com/lucasaym/imaclink/releases/latest)から **iMacLink-x.y.z.dmg** をダウンロードして開きます。
2. メインの Mac では **iMacLink Host** を「アプリケーション」にドラッグします。iMac では **iMacLink Viewer** を「アプリケーション」にドラッグします。
3. 2 台の Mac を Thunderbolt または Ethernet ケーブルでつなぎ、両方のアプリを開きます。

**初回起動。** アプリはまだ Apple の公証を受けていないため、macOS はそれぞれ一度だけブロックします。
- macOS 15 Sequoia 以降：アプリを開き、メッセージを閉じてから、*システム設定 › プライバシーとセキュリティ* で **このまま開く** をクリックします。
- macOS 14 以前（iMac など）：Control キーを押しながらアプリをクリックし、*開く* を選んで、もう一度 *開く* をクリックします。

**Mac 側の許可。** 求められたら *画面収録* を許可し、iMacLink Host を開き直します。サウンドには、システムオーディオの録音の許可も必要です。iMac のキーボードとマウスで Mac を操作するには *アクセシビリティ* を許可します。足りない許可はパネルに表示され、該当する設定へのボタンもあります。

| | メインの Mac（iMacLink Host） | iMac（iMacLink Viewer） |
|---|---|---|
| ハードウェア | Apple シリコン搭載 Mac | Intel 搭載 iMac（5K 2015、iMac17,1 で開発・テスト） |
| macOS | 13 Ventura 以降（サウンドは 14.2 以降） | 12.3 Monterey 以降 |

## 接続

| 接続方法 | 実効帯域 | 結果 |
|---|---|---|
| **Thunderbolt**（Thunderbolt ブリッジ） | 約 8〜10 Gbit/s | ネイティブ 5K で BC7 60 fps。2015 年の iMac は Thunderbolt 2 なので、Apple の Thunderbolt 3（USB-C）- Thunderbolt 2 アダプタ + Thunderbolt 2 ケーブルが必要です |
| **ギガビット Ethernet**（直結） | 1 Gbit/s | デスクトップでは BC7、動きが多いときは BC1 または HEVC |
| Wi-Fi | 不安定 | 既定では両側ともオフ |

ケーブルで直結すると、macOS が 169.254.x.x のアドレスを割り当て、Bonjour が自動で iMac を見つけます。見つからない場合：

```bash
open -a "iMacLink Host" --args --viewer 169.254.x.x
```

## iMac の推奨設定

1. Mac のパネル › **iMac**（または Viewer で ⌘,）→ **推奨の省エネ設定を適用…**（パスワードは iMac で入力）と **ログイン時に Viewer を開く**。
2. *システム環境設定 › ユーザとグループ › ログインオプション* → **自動ログイン**（FileVault がオンの場合は不可）。
3. *システム環境設定 › セキュリティとプライバシー › 一般* → スリープまたはスクリーンセーバ後の **パスワードを要求** をオフにします。オンのままだと、スリープ解除後に iMac のロック画面が Mac の画面を隠してしまいます。

## クラムシェルモード（MacBook）

電源に接続していれば、macOS は MacBook を閉じたまま動かし続けられます（Apple のクラムシェルモード）。**バッテリー駆動中は、閉じると必ずスリープします**。例外は `pmset disablesleep 1` を設定した場合で、これには管理者権限が必要です。

*Mac の電源 › 認証をインストール…* は `/etc/sudoers.d/imaclink` を一度だけ書き込みます（`visudo` で検証）。許可するのは次の 2 つのコマンドだけです：

```
<ユーザ名> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

クラムシェルモードが Mac を起こしておくのは配信中だけです。iMac の切断から 2 分後、バッテリー残量 20 % 未満、深刻な発熱時、アプリの終了時に自動でオフになります。アプリがクラッシュした場合は、次回起動時に通常のスリープに戻します。*認証を削除…* でルールを削除できます。手動ですべて戻すには `sudo pmset -a disablesleep 0`。

## 診断

- ログ：`~/Library/Logs/iMacLink/Host.log`（Mac）と `Viewer.log`（iMac）。
- Host のパネル › 詳細 › **診断情報を書き出す…**：両方のログと概要をまとめた zip をデスクトップに作ります。
- iMac で **i** キー（または ⌃⌥⌘I）：画面に統計を表示します（段階、フレームレート、帯域、処理時間、オーディオバッファ）。

## 制限事項

- プロトタイプのため、すべての構成ではテストしていません。期待どおりに動かない場合は、診断情報の zip を添えて Issue を作成してください。
- 仮想ディスプレイは CoreGraphics の非公開 API（`CGVirtualDisplay`）を使っています。DeskPad や BetterDisplay と同じものです。macOS のアップデートで使えなくなる可能性があります。
- サウンドには Mac 側で macOS 14.2 が必要です。逆方向のマイクには対応していません。
- iMac のキーボード：⌘Tab、Spotlight、Mission Control などのシステムショートカットは、Viewer より先に iMac が受け取ります。キーコードは物理的な位置なので、2 台の Mac で同じキーボード配列を使ってください。
- Wake-on-LAN は Ethernet のみで、iMac 側で `womp 1` が必要です（推奨設定に含まれます）。iMac から MacBook を起こすことはできません。
- ミラーリングでは、2 つの画面の縦横比が違うと画像が引き伸ばされます。

## 開発

ソースからのビルド、リリース、テストツールについては[英語版 README](README.md#development) を参照してください。

## ライセンス

MIT。[LICENSE](LICENSE) を参照してください。© 2026 Lucas Aymard.
