<div align="center">

<img src="assets/banner.svg" alt="differ.nvim — AI と一緒に、コードを一歩ずつ読む" width="100%">

<p>
<a href="https://github.com/kzzis/differ.nvim/actions/workflows/test.yml"><img src="https://img.shields.io/github/actions/workflow/status/kzzis/differ.nvim/test.yml?branch=main&style=flat-square&label=tests" alt="tests"></a>
<img src="https://img.shields.io/badge/Neovim-0.11%2B-57A143?style=flat-square&logo=neovim&logoColor=white" alt="Neovim 0.11+">
<img src="https://img.shields.io/badge/Lua-2C2D72?style=flat-square&logo=lua&logoColor=white" alt="Lua">
<img src="https://img.shields.io/badge/Claude_Code-D97757?style=flat-square&logo=claude&logoColor=white" alt="Claude Code">
<img src="https://img.shields.io/badge/Codex-412991?style=flat-square&logo=openai&logoColor=white" alt="Codex">
<a href="LICENSE"><img src="https://img.shields.io/github/license/kzzis/differ.nvim?style=flat-square" alt="MIT"></a>
</p>

**日本語** · [English](README.md)

[コードツアー](#コードツアー) · [インストール](#インストール) · [クイックスタート](#クイックスタート) · [機能](#機能) · [設定](#設定) · [プロバイダー](#プロバイダー) · [安全性](#安全性)

</div>

<br>

<p align="center">
<b>「これどう動くの？」と聞いて、その答えを自分のコードの上でたどる。</b><br>
differ.nvim は Claude・Codex・API 経由の任意のモデルと一緒にコードを読み、答えをあるべき場所 ── 説明しているその行のすぐ横 ── に表示します。
</p>

<p align="center">
  <img src="assets/tour-ja.gif" alt="コードツアー：関数を選んで質問し、ファイルをまたいで処理の流れを順にたどる" width="100%">
  <br>
  <sub>デモは<a href="demo/sample">サンプルリポジトリ</a>上で、台本どおりに答えるモック（<code>ai.provider = "mock"</code>）を使って録画しています ── <a href="#デモ">デモ</a> · <a href="assets/tour-ja.mp4">MP4</a></sub>
</p>

<br>

<table>
<tr>
<td width="33%" valign="top">

### 🧭 コードツアー
「どう動く？」と聞くと、答えがコード上の道順になる。ファイルをまたいで一歩ずつジャンプし、説明はその行の真下に。

</td>
<td width="33%" valign="top">

### 🔍 AI が書いた変更をレビュー
変更ファイル、単語差分とシンタックスハイライト付きの diff、AI との会話を横並びで。

</td>
<td width="33%" valign="top">

### 📍 答えは必ずコードに戻れる
参照はその場で開き、diff は答えに追従。本文中の <code>path:line</code> もクリックできる。

</td>
</tr>
<tr>
<td width="33%" valign="top">

### 🔒 AI は読むだけ
AI はファイルを読むことしかできない。提案された変更は差分で表示され、適用したときだけ書き込まれる。

</td>
<td width="33%" valign="top">

### 💬 どんなコードでも質問
diff だけでなく、任意の行・選択範囲・ファイル、リポジトリ全体とその git 履歴まで。

</td>
<td width="33%" valign="top">

### 🔌 AI は自由に選べる
サブスクで動く Claude Code / Codex（API キー不要）、または HTTP 経由の任意のモデル ── Anthropic、OpenAI、OpenRouter、Ollama、LM Studio。

</td>
</tr>
</table>

<p align="center"><i>AI がコードを書く速さに、人が読む速さが追いつかない。differ.nvim は「読む」ためのツールです。</i></p>

## コードツアー

ツアーとは、コードの中を順番にたどる形の答えです。「リクエストはここに来て、次にこれが呼ばれ、最後にこれが書き込まれる」。differ は各ステップを**コードそのものの上に**表示します。対象の行がハイライトされ、説明はその下に仮想行（virtual lines）として描かれるので、ファイルが書き換わることはありません。

```
  12 export async function placeOrder(body: OrderRequest) {
  13   if (!body.customerId || !body.items?.length) {
  14     return { status: 400, json: { error: "customerId and items are required" } };
  15   }
     ╭─ 󰆋 1/7
     │ POST /ordersはここに来る（server.tsがメソッドとパスで振り分け）。
     │ customerIdかitemsが無ければ、何も触らずに400で終わる。
     ╰─ <CR> next · q end
```

### ツアーを始める

| どこから | 方法 |
|---|---|
| リポジトリ内のファイルを開いた任意のバッファ | 行を選択して `:'<,'>DifferTour`（カーソル行からなら `:DifferTour`）。質問欄が開くので、`<CR>` を押せば既定の質問「この処理の流れを、順番にコードをたどりながら説明して」が送られます。自分で質問を書いても構いません。 |
| 質問をその場で指定 | `:DifferTour トークンはどうやって更新される？` ですぐに送信。 |
| リポジトリ全体 | `:DifferTour repo メールはどの順番で送られる？` で、カーソルの位置に関係なくリポジトリ全体について質問。ファイルを開いていなければ、`:DifferTour`（と `:DifferAsk`）はそもそもリポジトリについての質問になります。 |
| ふつうの質問 | `:DifferAsk` や `a` でコードの流れや順番を聞くと（「メールはどの順番で送られる？」）、AI がツアー向きの質問だと判断したときは答えがツアーになります。コードの横ではそのまま始まり、レビュータブではステップがチャットで待機します。`:DifferTour` のときだけにしたいなら `review.auto_tour = false`。 |
| チャット | `gw` で、それまでの会話で話題にしていたコードをツアー。先に質問してから「見せて」という使い方ができます。 |
| レビュータブ（`:Differ`） | diff や表示中のソースで行を選んで `:DifferTour`。ツアーは通常のタブページで開くので、コードを画面いっぱいに使えます。 |

よく使うならマッピングしておくと便利です。

```lua
vim.keymap.set("n", "<leader>dt", "<cmd>DifferTour<cr>", { desc = "Differ: この行からツアー" })
vim.keymap.set("x", "<leader>dt", ":DifferTour<cr>", { desc = "Differ: 選択範囲のツアー" })
```

### ツアーを進める

AI が答えている間、チャットには AI が読んだファイルや検索した内容が表示されます。答えが届くと、コードウィンドウがステップ 1 にジャンプします。

| どこで | キー | 動作 |
|---|---|---|
| 現在のステップのバッファ | `<CR>` | 次のステップ（必要なら次のファイルを開く） |
| 現在のステップのバッファ | `<BS>` | 前のステップ |
| 現在のステップのバッファ | `q` | ツアー終了（ハイライトと説明が消える） |
| チャット | ステップ上で `<CR>` | そのステップへジャンプ |
| どこでも | `:DifferTourNext` / `:DifferTourPrev` / `:DifferTourEnd` | 上と同じ操作を任意のウィンドウから（終了後の `:DifferTourNext` は最後のツアーを最初から再開） |

ステップ用のキーは**現在のステップのバッファだけで、ツアー中だけ**有効です。`<CR>`・`<BS>`・`q` に設定していた自分のマッピングは、次のステップへ移るかツアーを終えると元に戻ります。キーは `keys.tour_next`・`keys.tour_prev`・`keys.tour_end`（`gw` は `keys.tour`）で変更できます。

チャットにはツアー全体が残ります。1〜3 文の要約のあとに全ステップの場所と説明が並び、現在のステップには `▶` が付きます。どのステップについても `a` で追加の質問ができ、会話はそのまま続きます。

<details>
<summary><b>仕組み</b></summary>

- 質問は、選択したコード（またはカーソル行）と「ツアー形式で答えること」という指示と一緒に送られます。ステップは 3〜12 個、コードが実行される順に並び、それぞれ現在のコードの短い範囲を指し、説明は 5 行以内です。
- AI は読み取り専用のツールでリポジトリを読み、ほかのファイルへの呼び出しも追いかけます。
- ステップの場所は、ほかの参照と同じく信頼しない前提で扱います。パスは（シンボリックリンクも含めて）リポジトリ内に解決できなければならず、できなければ警告を出してそのステップを拒否します。次のステップへはそのまま進めます。
- 別の場所で入力している最中に答えが届いた場合、カーソルを奪いません。「The tour is ready: `:DifferTourNext` starts it」と通知されます。

</details>

## 必要なもの

- Neovim 0.11 以降
- `git`
- AI プロバイダーのいずれか
  - ログイン済みの [Claude Code](https://claude.com/claude-code)（`$PATH` 上に `claude`）
  - ログイン済みの [Codex CLI](https://github.com/openai/codex)（`codex login`、`$PATH` 上に `codex`）
  - [HTTP プロバイダー](#http-api)用の `curl` と API キー（Ollama などのローカルサーバーならキー不要）
  - 何もなくても、[`mock` プロバイダー](#mock)でオフラインのまま UI を試せます
- アイコン表示用の [Nerd Font](https://www.nerdfonts.com)（または `ui.icons` で好きな文字に変更）
- 任意：`nvim-web-devicons` か `mini.icons`（ファイルアイコン）、treesitter パーサー（シンタックスハイライト）

## インストール

[lazy.nvim](https://github.com/folke/lazy.nvim)：

```lua
{
  "kzzis/differ.nvim",
  cmd = { "Differ", "DifferAsk", "DifferTour", "DifferClose", "DifferRefresh", "DifferToggleChat",
          "DifferCancel", "DifferReset", "DifferTerminal", "DifferBack" },
  keys = {
    { "<leader>df", "<cmd>Differ<cr>", desc = "Differ: 変更をレビュー" },
    { "<leader>dt", "<cmd>DifferTour<cr>", desc = "Differ: この行からツアー" },
    { "<leader>dt", ":DifferTour<cr>", mode = "x", desc = "Differ: 選択範囲のツアー" },
    { "<leader>da", "<cmd>DifferAsk<cr>", desc = "Differ: この行について質問" },
    { "<leader>da", ":DifferAsk<cr>", mode = "x", desc = "Differ: 選択範囲について質問" },
  },
  opts = {},
}
```

ほかのプラグインマネージャーでは、リポジトリを追加して `require("differ").setup({})` を呼んでください。

## クイックスタート

1. git リポジトリ内の任意のファイルを開き、関数を選択して `:'<,'>DifferTour`。`<CR>` で既定の質問を送り、答えが届いたら `<CR>` でステップを進めます。
2. AI にコードを書かせたあとは `:Differ` で変更をレビュー。`]c` / `[c` でハンク間を移動、`K` で「なぜこう書いたか」の解説、`a` で質問。

## 機能

### diff のレビュー

`:Differ` で 3 つのペインを持つタブが開きます。

```
┌ Changes ──┬ diff ─────────────────────┬ Claude ─────────────┐
│ files     │ unified diff of the file  │ question / answer   │
│ + status  │ (word diff, syntax)       │ code under each ref │
└───────────┴───────────────────────────┴─────────────────────┘
```

- `HEAD` に対する git の変更（ステージ済み・未ステージ・未追跡）を表示し、ファイルが変わると自動で更新します。別のリビジョンと比べるなら `git.base` を設定します。
- ファイル一覧には 2 つの表示があります。`list`（1 行に 1 ファイルとそのディレクトリ）と `tree`（ディレクトリごとにまとめて表示。サブディレクトリを 1 つだけ持つディレクトリは `src/app/` のように 1 行にまとめる）。`t` で切り替え。ツリーではディレクトリを閉じたり（`▸`、右端に含まれるファイル数）開いたり（`▾`）でき、`]f` / `[f` は画面の並び順に従い、閉じたディレクトリは飛ばします。表示形式と閉じたディレクトリは、Neovim を起動している間リポジトリごとに次の `:Differ` まで保持されます。初期表示は `ui.files_view` で設定。
- 現在のハンク、選択した diff の行（`a`）、ファイル（ファイル一覧で `a`）、すべての変更（`:DifferAsk all`）について質問できます。追加の質問は文脈を引き継ぎます。
- 答えがコードを指していると、diff が自動でその場所へ移動します（止めるには `review.follow_references = false`）。答えの下には参照先のコードが表示され、`<CR>` で中央のペインに開きます。本文中に書かれた `path:line` や、削除された行の以前のバージョンにも対応しています。

### 「なぜこう書いた？」ノート

ハンク上で `K` を押すと、なぜこのように実装されたのかを AI に聞き、ハンクのヘッダーのすぐ下に短いノートとして表示します。`K` は既定の質問が入った質問欄を開き（Enter で送信、編集してからでも可）、`gK` はすぐに送信します。ビジュアルモードではどちらも選択した行だけが対象です。ノートは仮想行だけで、ファイル・git・diff は一切変更されず、ハンクが変わると消えます。`gh` で表示／非表示。ノートのあるハンクで `a` を押すと、そのノートの質問と答えから会話を続けられます。

### 任意のコードについて質問

diff だけではありません。中央のペインに表示したソース（`a` / ビジュアル `a`）や、**リポジトリ内のファイルを開いた任意のバッファ**（`:'<,'>DifferAsk`）でコードを選び、質問したり変更を頼んだりできます。範囲を付ければその行について、付けなければカーソル行について、`:DifferAsk file` ならファイル全体について質問します。

通常のバッファではコードは画面に残ったままで、現在のタブの右側にチャットと質問欄だけが開きます（変更が何もなくても使えます）。答えの中のコードの場所で `<CR>` を押すとコードウィンドウに開き、`q` でチャットを隠し（会話は保持され、もう一度質問するか `:DifferToggleChat` で再表示）、`:Differ` で同じ会話のままレビュー画面を開き、`:DifferClose` で終了します。バッファの内容は保存前の変更も含めてそのまま送られます。

### 変更の提案

チャットで「ここに nil チェックを追加して」「これをリネームして」のように変更を頼むと、AI が編集を提案します。それぞれチャットに小さな差分として表示され、適用するまでは何も書き込まれません。`ga` で 1 つ適用、`gA` でその答えの提案をすべて適用、`gr` で 1 つ却下（失敗したものは再度適用できます）。ファイルへの書き込みは differ 自身が行い、diff ペインが更新され、次の質問ではどの提案を適用・却下したかが AI に伝わります。変更を適用する前に、そのバッファは保存しておいてください。

### レビューコメントと修正依頼

行（または選択範囲）で `c` を押すとレビューコメントを追加します。同じキーで編集、空にすると削除です。`gC` でコメント一覧。コメントは再読み込み後も対象の行に追従し、行が変わると outdated と表示されます。

`S` ですべてのコメントを 1 つの修正依頼として送ります。送り先は：

- **読み取り専用のチャット**
- **Claude Code**：ファイルを編集できる対話セッションで、編集のたびに確認を求めます。セッションは Neovim を起動している間リポジトリごとに記憶され、もう一度送ると続きから再開するか聞かれます。`gT` で再表示、終了後も `gL` で出力を確認できます
- **Markdown としてコピー**、または**ファイルに保存**

何かを編集するのは Claude Code を選んだときだけです。

### git 履歴

`:DifferAsk repo` でリポジトリとその履歴について質問できます（「この変更はいつ、なぜ入った？」）。ファイルを開いていないときの `:DifferAsk` も同じです。Claude Code と HTTP プロバイダーは differ が提供する 4 つの読み取り専用ツール（log、show、blame、ファイルの過去のバージョン）で履歴を読み、Codex は読み取り専用サンドボックスで `git` を実行します。`ai.history = false` で無効化できます（ツールがなくなります。Codex は引き続き `git` を実行できます）。

### ペインとレイアウト

- ペインは 1〜3 つ。`<leader>dz` でカーソルのあるペインを全画面表示します（狭いターミナルで便利）。ズーム中は `]w` / `[w` で全画面にするペインを切り替え、別のペインが必要な操作をするとそのペインに入れ替わります（`a` は質問欄付きのチャット、`]c` や参照を開くと diff）。もう一度 `<leader>dz` で元のペイン構成に戻ります。
- `:DifferPanes diff chat`（`files`・`diff`・`chat` の任意の組み合わせ。指定なしで 3 つすべて）や `<leader>dl` / `<leader>dc` / `<leader>dd` で表示するペインを直接選べます。隠したペインは元の状態のまま戻ります。参照の自動追従で隠した diff が再表示されることはありません。
- ペイン間の移動は普段のウィンドウ操作（`<C-w>h/j/k/l`、AstroNvim の `<C-h/j/k/l>`）か `]w` / `[w` で。
- マウス：ファイルをクリックで選択（ダブルクリックで diff へ）、チャット内のコードの場所やファイルをクリックで開く、中央ペイン上部の `Files` / `Chat` をクリックでそのペインを表示／非表示。
- `:DifferTerminal`（チャットでは `T`）で、同じセッションを本物の Claude Code / Codex の UI で続けられます。

## キー

<details>
<summary>すべてのキー ── バッファローカルで、どれも <code>keys</code> で変更可能</summary>

バッファローカルで、すべて `keys` で変更できます（`false` で無効化）。

| ペイン | キー | 動作 |
|---|---|---|
| すべて | `]c` `[c` | 次／前のハンク（カウント可） |
| すべて | `]f` `[f` | 次／前のファイル |
| すべて | `R` | すぐに更新 |
| すべて | `q` | 閉じる |
| すべて | `<C-c>` | 実行中のリクエストをキャンセル |
| すべて | `<leader>dl` / `<leader>dc` / `<leader>dd` | ファイル一覧／チャット／diff を表示・非表示 |
| すべて | `<leader>dz` | カーソルのあるペインを全画面に。もう一度で元に戻す |
| すべて | `]w` `[w` | 次／前のペイン（ズーム中はそのペインを全画面に） |
| ファイル一覧 | `<CR>` | diff へフォーカス（ツリー表示のディレクトリ上では開閉） |
| ファイル一覧 | `a` | ファイルについて質問 |
| ファイル一覧 | `t` | リスト表示とツリー表示を切り替え |
| ファイル一覧（ツリー） | `za` / `zM` / `zR` | ディレクトリの開閉／すべて閉じる／すべて開く |
| diff | `<CR>` | この行のソースを開く（削除行は以前のバージョン） |
| diff | `a` / ビジュアル `a` | ハンク／選択した行について質問 |
| diff | `K` / `gK`（ビジュアルも可） | なぜこう書いたかを解説：質問欄を開く／すぐに送信 |
| diff | `gh` | ノートの表示・非表示 |
| diff | `c` / ビジュアル `c` | 行／選択した行にコメント |
| diff | `gC` | コメント一覧 |
| diff | `S` | コメントを修正依頼として送る |
| diff / チャット | `gT` / `gL` | Claude Code の編集セッションを再開／最後の出力を再表示 |
| チャット | `a` | 追加の質問 |
| チャット | `<CR>` | カーソル下の参照やツアーのステップを開く |
| チャット | `gw` | 会話で話題にしているコードのツアー |
| チャット | `ga` / `gr` / `gA` | カーソル下の提案を適用／却下／その答えの提案をすべて適用 |
| チャット | `]]` `[[` | 次／前のやりとり（折りたたみ：`za`・`zM`・`zR`） |
| チャット | `T` | 本物の Claude Code UI で続ける |
| ツアーのステップ | `<CR>` / `<BS>` / `q` | 次のステップ／前のステップ／ツアー終了 |
| 表示中のソース | `<BS>` `q` | diff に戻る |
| 表示中のソース | `a` / ビジュアル `a` | 行／選択した行について質問（diff ではなく現在のファイル） |
| 質問欄 | `<CR>` / `<C-j>` | 送信／改行 |

</details>

## コマンド

<details>
<summary>すべてのコマンド</summary>

| コマンド | 動作 |
|---|---|
| `:Differ` | レビュータブを開く |
| `:DifferTour [repo] [質問]` | 範囲またはカーソル行から（`repo` ならリポジトリ全体の）コードツアー |
| `:DifferTourNext` / `:DifferTourPrev` / `:DifferTourEnd` | ツアーを進める・戻る／終了 |
| `:DifferAsk [hunk\|file\|all\|repo]` | コード・diff・リポジトリについて質問 |
| `:DifferExplain [質問]` / `:DifferExplainToggle` / `:DifferExplainClear` | ハンクの下にノート／ノートの表示切替／削除 |
| `:DifferComment` / `:DifferComments` / `:DifferCommentsClear` / `:DifferSubmit` | レビューコメントと修正依頼 |
| `:DifferEdit` / `:DifferTerminalLog` | 編集セッションを再開／出力を表示 |
| `:DifferTerminal` | 本物の Claude Code / Codex の UI で続ける |
| `:DifferCancel` / `:DifferReset` | リクエストをキャンセル／会話を忘れる |
| `:DifferFilesView [list\|tree]` | ファイル一覧の表示形式 |
| `:DifferToggleFiles` / `:DifferToggleChat` / `:DifferToggleDiff` | ペインの表示・非表示 |
| `:DifferZoom` / `:DifferPanes [files] [diff] [chat]` | ズーム／表示するペインを選ぶ |
| `:DifferNextHunk` / `:DifferPrevHunk` / `:DifferBack` | 移動 |
| `:DifferRefresh` / `:DifferClose` | 更新／閉じる |

詳しくは `:help differ` を参照してください。

</details>

## 設定

<details>
<summary>既定値</summary>

既定値（[`lua/differ/config.lua`](lua/differ/config.lua) を参照）：

```lua
require("differ").setup({
  ai = {
    provider = "claude",          -- "claude" | "codex" | "api" | "mock"
    history = true,               -- AI が git 履歴を読めるようにする（:DifferAsk repo を参照）
    max_context_chars = 60000,    -- 質問と一緒に送る diff の上限
    exclude = { ".env", ".env.*", "*.pem", "*.key", "id_rsa*", "secrets/**" }, -- AI には送らない
    claude = { cmd = "claude", model = nil, extra_args = {}, timeout_ms = 300000 },
    codex = { cmd = "codex", model = nil, extra_args = {}, timeout_ms = 300000 },
    mock = { words_per_tick = 3, delay_ms = 0, tool_delay_ms = 0 }, -- response = function(request) ... end
    api = { format = "anthropic", url = nil, model = nil, api_key_env = nil, auth_cmd = nil,
            max_tokens = 16000, effort = "medium", fallbacks = "default", structured = true,
            max_steps = 25, headers = {}, curl = "curl", timeout_ms = 300000 },
  },
  git = { base = nil, include_untracked = true }, -- base が nil なら HEAD
  ui = { files_width = 38, files_view = "list", chat_width = 50, syntax = true, word_diff = true,
         icons = { user = "󰌢", ai = "󰚩", tour = "󰆋", note = "󰌵" } },
  review = { auto_refresh = true, refresh_debounce_ms = 300, follow_references = true,
             auto_tour = true }, -- コードの流れを聞く質問にもツアーで答える
  keys = { tour = "gw", tour_next = "<CR>", tour_prev = "<BS>", tour_end = "q", ... },
})
```

</details>

## プロバイダー

| プロバイダー | 設定 | 必要なもの |
|---|---|---|
| **Claude Code**（既定） | ── | サブスクでログインした `claude` CLI |
| **Codex** | `ai.provider = "codex"` | `codex` CLI と `codex login` |
| **HTTP API** | `ai.provider = "api"` | `curl` と API キー、またはローカルサーバー（Ollama、LM Studio） |
| **mock** | `ai.provider = "mock"` | なし ── オフラインで UI を試す、デモを台本化する |

### Claude Code

既定のプロバイダーです。サブスクリプションでログインした `claude` CLI を使うので、API キーは不要です。リクエストは常に `Read`・`Grep`・`Glob` ツール（と differ の読み取り専用の git 履歴ツール）だけで実行されるため、AI は読むことはできても編集はできません。

### Codex

<details>
<summary>詳細</summary>

```lua
require("differ").setup({ ai = { provider = "codex", codex = { model = nil } } })
```

基本的に Claude Code と同じように動きます。違いは次のとおりです。

- Codex は読み取り専用サンドボックスでコマンド（`rg`、`sed -n`、`git log` など）を実行してリポジトリを読みます。チャットではそれらを Read・Search・Find に分類し、それ以外のコマンドは Run に表示します。
- 答えは逐次ではなく、Codex が終わった時点でまとめて届きます。
- 修正依頼（`S` → Codex）は、書き込みのたびに承認が必要な読み取り専用サンドボックス（`--ask-for-approval on-request`）で Codex を開きます。Codex には事前にセッション ID を渡せないため、「前のセッションを続ける」はリポジトリの直近の対話セッションを再開します（`codex resume --last`）。
- Codex の設定にある MCP サーバーは読み込まれたままです（実行ごとに無効化する手段がないため）。いずれかが呼ばれるとリクエストは中止されます。
- フラグは現行の Codex CLI（`exec --json`、`--output-schema`、`exec resume`）で確認済みです。お使いのバージョンで必要なものは `ai.codex.extra_args` で渡してください。

</details>

### HTTP API

<details>
<summary>詳細</summary>

`ai.provider = "api"` は `curl` で HTTP 経由でモデルと通信します。モデルからはファイルが見えないため、differ は読み取り専用のツール `read_file`・`search`（`git grep`）・`list_files`（`ai.history` が有効なら git 履歴ツールも）をモデルに渡し、リポジトリ内で自ら実行します。リポジトリ外・`.git` 内・`ai.exclude` に一致するパスは拒否し、書き込みは一切行いません。答え・参照・ツアー・変更の提案は CLI プロバイダーと同じように動きます。

Anthropic（既定の形式）：

```lua
require("differ").setup({ ai = { provider = "api" } }) -- model: claude-opus-5-6
```

```
ant auth login   # または ANTHROPIC_API_KEY を設定。ant CLI: https://platform.claude.com/docs/en/cli-sdks-libraries/cli/quickstart
```

differ は `ANTHROPIC_API_KEY`、`ANTHROPIC_AUTH_TOKEN`、`ant auth login` のプロファイル（`ant auth print-credentials --access-token`）の順に読みます。トークンを出力する任意のコマンドを `api.auth_cmd` に設定することもできます。Claude Opus 5.6 には 30 日間のデータ保持が必要です。ゼロデータ保持の環境では `api.model = "claude-opus-5-5"` を設定してください。リクエストは `effort = "medium"` のアダプティブ思考と、サーバー側の拒否時フォールバック（`fallbacks = "default"`。プロキシや古いモデルでは `false` で無効化）を使います。

OpenAI 互換：

```lua
-- OpenAI
ai = { provider = "api", api = { format = "openai", model = "<model>" } }            -- OPENAI_API_KEY
-- Ollama（キー不要）
ai = { provider = "api", api = { format = "openai", model = "qwen2.5-coder",
       url = "http://localhost:11434/v1/chat/completions", structured = false } }
-- OpenRouter
ai = { provider = "api", api = { format = "openai", model = "<model>",
       url = "https://openrouter.ai/api/v1/chat/completions", api_key_env = "OPENROUTER_API_KEY" } }
```

`structured = true` は differ のスキーマに沿った JSON で答えるよう求めます（`response_format` の json_schema）。対応していないサーバーでは無効にしてください。その場合、プレーンテキストの答えが参照やツアーのステップなしでそのまま表示されます。ファイルを読むにはツール呼び出しに対応したモデルが必要で、非対応なら diff だけを見て答えます。

CLI プロバイダーとの違い：会話は Neovim のメモリに保持されます（`:DifferReset` で忘れます）。答えはまとめて届きます。ターミナル UI がないため、`T` と修正依頼の編集セッションは使えません（コメントはチャットに送ってください）。キーは環境変数かコマンドから取得し、コマンドラインには載せず、自分だけが読める一時ファイル経由で `curl` に渡します。

</details>

### mock

`ai.provider = "mock"` は AI を使わず、決まった返事を返します。オフラインで UI を試すのに使えます。`ai.mock.response` に、リクエストを受け取って答え（本文・参照・ツアーのステップ・先に表示するツール呼び出し）を返す関数を渡せば、答えを台本化できます。録画用の [`demo/init.lua`](demo/init.lua) がその例です。

## 安全性

AI を読み取り専用にしているのはプロンプトではなく**ツールの制限とサンドボックス**です。AI が返すものは、使う前にすべて検証します。

<details>
<summary>具体的に何を強制しているか</summary>

- Claude Code：すべてのリクエスト（再開したセッションも含む）に `--tools Read,Grep,Glob --permission-mode dontAsk --strict-mcp-config` を渡します。`ai.history` が有効なら differ 独自の読み取り専用 git 履歴ツールを追加しますが、`ai.exclude` に一致するファイルは決して見せません。アダプターは Claude が報告するツール一覧を確認し、それ以外が含まれていれば中止します。
- Codex：すべてのリクエスト（再開したスレッドも含む）を `codex exec --sandbox read-only -c approval_policy="never"` で実行するので、Codex が実行するコマンドは読めても書けません。それでもファイル変更や MCP ツールの呼び出しが報告された場合、アダプターは中止します。
- `ai.exclude` に一致するファイルの diff は送りません。
- AI が返すパス（参照やツアーのステップ）は信頼しません。シンボリックリンクも含めてリポジトリ内のファイルに解決できなければ拒否します。
- AI が読んだり見たりするもの（diff の内容やファイル）は、システムプロンプト上ではデータとして扱わせていますが、AI を読み取り専用にしているのはプロンプトではなくツールの制限です。
- 変更の提案も信頼せず、適用時に改めて確認します。ファイルはリポジトリ内（シンボリックリンクも含む）で `.git` 内でも `ai.exclude` に一致するものでもないこと、そのバッファに未保存の変更がないこと、置き換える文字列が現在のファイル内にちょうど 1 回だけ現れること、新規ファイルは存在しない場所にだけ作成すること。それ以外は拒否してチャットに表示します。
- 質問と対象のコードは、Claude Code CLI 経由で Anthropic に、Codex CLI 経由で OpenAI に送られます。`api` では、モデルがツールで読んだファイルの内容と一緒に、設定した URL に送られます。

</details>

## デモ

上の録画は、小さな TypeScript の注文 API である [`demo/sample`](demo/sample)（`POST /orders` → 在庫確保 → 決済 → 注文保存 → イベント通知）を使っています。`mock` プロバイダーと台本どおりの答えで differ を動かしているので、毎回同じ結果になり、ログインも不要です。

```sh
demo/setup.sh /tmp/shop-api          # サンプルを /tmp/shop-api に git リポジトリとしてコピー
cd /tmp/shop-api && DEMO_LANG=ja nvim -u /path/to/differ.nvim/demo/init.lua src/routes/orders.ts
# あとは 12GV36G:DifferTour<CR><CR> を入力し、<CR> / <BS> / q で操作
```

`DEMO_LANG=ja` で台本の答えが日本語になります（指定しなければ英語）。GIF を録り直すには [VHS](https://github.com/charmbracelet/vhs)・`ttyd`・`ffmpeg`・Nerd Font（日本語版は Noto Sans CJK などの CJK フォントも）が必要です。

```sh
demo/record.sh ja    # assets/tour-ja.gif と .mp4
demo/record.sh en    # assets/tour-en.gif と .mp4
```

本物のプロバイダーでサンプルを試せば、AI 自身の答えでツアーが見られます。

## 開発

```
make test        # plenary.nvim が必要（自動で見つからなければ PLENARY=/path/to/plenary.nvim）
```

テストは偽の `claude`・`codex`・`curl` スクリプトとモックアダプターを使うので、オフラインで実行できます。

## ライセンス

MIT

---

<p align="center"><sub>differ.nvim がコードを読む助けになったら、⭐ をもらえると他の人にも届きやすくなります。</sub></p>
