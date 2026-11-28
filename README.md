# Dotscape

PC のホーム画面（デスクトップ）に置く、動く壁紙。夜の高速や夕方の海が、全部丸いドットで流れていく。明るいところほどドットが大きい。アイコンの裏でずっと動いているので、ふと目をやると景色が少し進んでいる。

![夕方の海](docs/sunset-sea.png)

[Claude Code](https://claude.com/claude-code) と相談しながら作った。

## ダウンロード

[Releases](https://github.com/Abx-muse/dotscape/releases/latest) から `Dotscape-v1.0.0-win-x64.zip` を落として展開し、`Dotscape.exe` を開く。.NET などを別に入れる必要はない（全部入りの exe・約46MB）。

署名していないので、初回に SmartScreen の警告が出ることがある。そのときは「詳細情報」→「実行」。

Windows 11（25H2 で動作を確認。それより前のデスクトップの形に貼るコードもあるけど、そっちは試していない）と、OpenGL 3.3 が動く GPU が要る。

起動するとタスクトレイに入る。右クリックでメニュー、ダブルクリックで壁紙とウィンドウを切り替える。ウィンドウでは F11 で全画面、←→ でシーン、Space で一時停止。

## シーン

| | |
|---|---|
| ![夜の高速](docs/night-highway.png) 夜の高速 | ![夕暮れの高速](docs/dusk-highway.png) 夕暮れの高速 |
| ![夜の海](docs/night-sea.png) 夜の海 | ![トンネル](docs/tunnel.png) トンネル |
| ![夜の電車](docs/night-train.png) 夜の電車 | ![雨の窓](docs/rainy-window.png) 雨の窓 |
| ![夜のガソリンスタンド](docs/gas-station.png) 夜のガソリンスタンド | ![真上から見た高速](docs/aerial-highway.png) 真上から見た高速 |
| ![ネオンの街](docs/neon-city.png) ネオンの街 | |

10のシーンのどれかに固定するか、10分ごとに順番に流す。切り替えは3秒かけてゆっくり混ざる。

## できること

- デスクトップのアイコンの裏で動く（壁紙として表示）。ウィンドウや全画面でも見られる
- デスクトップに操作パネルを置ける。シーン、一時停止、ドットの細かさをクリックで変えられる。パネルもアイコンの裏にあるけど、アイコンのすき間からそのまま押せる（重なったところはアイコンが優先）
- 複数モニター対応。モニターごとの DPI に合わせてドットの大きさをそろえる
- 最大化や全画面のアプリで隠れたモニターは描かない（GPU を使わない）
- タスクトレイのメニューから、ドットの細かさ・動きの速さ・30/60fps・単色・Windows 起動時に始める、を切り替える

## 自分でビルドする

[.NET 9 SDK](https://dotnet.microsoft.com/download/dotnet/9.0) が要る。

```powershell
dotnet publish -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=none -o app
.\app\Dotscape.exe
```

.NET 9 デスクトップランタイムが入っている PC だけで使うなら、`--self-contained false` にすると exe が 350KB ほどになる。

## しくみ

1. シーンはすべてシェーダーの中で描いている（`shaders/scene.glsl`）。画像や動画のファイルは使っていない
2. 1パス目で景色を低い解像度の HDR テクスチャに描く
3. 2パス目で六角格子に並べたドットに変える（`shaders/dots.glsl`）。ドットの面積を明るさに比例させ、まわりにかすかなにじみを足す

C# の WinForms（トレイ）と、P/Invoke で直接呼ぶ OpenGL だけで書いていて、外部のライブラリは使っていない。

壁紙の層に描く手順は Windows のバージョンで変わる。24H2 以降の新しいデスクトップの形では、次の3つを全部守らないと何も映らなかった。

- 描く窓を Progman の子のレイヤードウィンドウにする。これには exe のマニフェストに Windows 8 以降の `supportedOS` が要る
- OpenGL のピクセル形式は、窓を「子・レイヤード」にしたあとで設定する
- 窓はアイコン層（SHELLDLL_DefView）のすぐ下に置く

## 見た目を試す

```powershell
$env:DOTSCAPE_SHADERS = "$PWD\shaders"
.\bin\Release\net9.0-windows\Dotscape.exe --snapshot 2 60 1920 1080 out
```

シーン番号（0〜9）、秒、幅、高さ、出力ファイル名の頭を渡すと、その瞬間を PNG に書き出す。`DOTSCAPE_SHADERS` を指定すると、ビルドし直さなくてもシェーダーの変更が反映される。

## ライセンス

MIT
