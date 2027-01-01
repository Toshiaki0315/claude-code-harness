# プロジェクトルール（Codex 用の入口）

このプロジェクトのルールは、Claude Code と共通の `CLAUDE.md` に書いてある。
**作業を始める前に `CLAUDE.md` を最後まで読み、そのとおりに進めること。**
コマンド表・規約・報告フォーマットは `CLAUDE.md` だけにあり、直すときも `CLAUDE.md` を直す。

## 絶対禁止事項

- **`git push` を実行しない。** リモートへの反映は人間が行う。
  `gh pr create` などの外部送信も同様に禁止。
- main / master ブランチへの直接コミットをしない。
- `git reset --hard`、`git clean -fd`、強制プッシュ等の破壊的操作をしない。
  `git checkout -- <ファイル>` や `git stash drop` で、未コミットの変更を消すこともしない。
- テストを削除・skip・期待値を緩めて「通す」ことをしない。
  テスト自体が誤っていると判断した場合は、変更せず理由を報告する。
- 合否の基準を、開発ループの中で書き換えない（要件ファイル、`CLAUDE.md`、`AGENTS.md`、
  `docs/harness-loop.md`、`scripts/run-loop.sh`、`scripts/dashboard.sh`、`scripts/harness-check.sh`）。
  基準の側に問題があると判断した場合は、変更せず理由を報告する。
- 要件に書かれていない機能追加・仕様変更を勝手にしない。
  必要だと判断したら、実装せず報告に「提案」として書く。
- `.env`、鍵ファイル、認証情報を読まない・コミットしない。
- 依存ライブラリの追加は、要件に明記がある場合か、報告で提案して承認を得た場合のみ。

## Codex での読み替え

`CLAUDE.md`、`docs/harness-loop.md`、`.claude/` の中の Claude Code 専用の書き方は、次のように読み替える。

| 書いてあること | Codex ですること |
|---|---|
| `/dev-loop <要件ファイル>`、`/verify-only <要件ファイル>` | `$dev-loop <要件ファイル>`、`$verify-only <要件ファイル>` |
| サブエージェントに委譲する | `.codex/agents/` にある同じ名前の担当（`implementer`、`tester`、`reviewer`、`requirements-verifier`）を起動して任せる。開発ループでは、必ず起動すること。**起動するときは `fork_turns` に `none` を指定し、それまでの会話を引き継がせない**（指定しないと全て渡る）。代わりに、要件ファイルのパス、作業ブランチ、頼む作業、必要なファイルのパス、修正なら直す指摘や失敗の内容を、依頼文に書く。**`reviewer` と `requirements-verifier` への依頼文には、他の担当の実行結果・報告・評価を書かない**（それを根拠に判定してしまうため）。担当自身は、さらに担当を起動しない |
| Bash ツールの `description` を日本語で付ける | 承認を求めるときの理由（`justification`）を、日本語の1行で書く。何をするかと、書き換え・インストール・通信の有無を入れる |
| Read / Grep / Glob、Write / Edit ツールを使う | ファイルを読む・探すときは `cat` や `rg`、編集は `apply_patch` を使う |
| Bash は使えない（`reviewer`） | ファイルを読む・探すためのコマンドだけを使う |
| `.claude/settings.json` の allow / ask / deny | `.codex/config.toml` と `.codex/rules/harness.rules` |

## Codex でのコマンドの実行

- コマンドはサンドボックスの中で動き、外部とは通信できない。依存の追加（`npm install`、`cargo add`、`uv add` など）のように
  通信が要るものは、最初からサンドボックスの外での実行（`require_escalated`）を求め、人間の承認を待つ。
- サンドボックスや規則で止められた操作を、別の書き方やスクリプトで回り込まない。止まった事実を報告する。
- `CLAUDE.md` のコマンド表にあるものは、1つずつ、書かれたとおりに実行する。`;`、`&&`、`|`、`2>&1` を付けると、
  許可の規則と一致しなくなる。
