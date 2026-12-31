---
name: verify-only
description: 要件ファイルの受け入れ条件だけを照合する（実装はしない）。$verify-only と書かれたときだけ使う。
---

`$verify-only` の後ろに書かれたパスが、対象の要件ファイル。書かれていなければ、始めずに尋ねる。

1. `CLAUDE.md` と `.claude/commands/verify-only.md` を最後まで読み、その手順に従う。
   文中の `$ARGUMENTS` は、要件ファイルのパスに読み替える。
2. 照合は `requirements-verifier`、テストは `tester` の担当（サブエージェント）を必ず起動して任せる。
   **このスキルは、担当の起動を明示的に求めている。** 担当を起動できない場合は、続けずに報告する。
   起動のたびに `fork_turns` に `none` を指定し、必要なことは依頼文に書く（会話を引き継ぐと、独立した目で確かめられない）。
   照合の依頼文には、他の担当の実行結果・報告・評価を書かない。照合の検証コマンドは、`requirements-verifier` 自身に実行させる。
3. Claude Code 専用の書き方は、`AGENTS.md` の「Codex での読み替え」に従う。
