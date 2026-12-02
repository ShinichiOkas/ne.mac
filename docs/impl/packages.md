# packages.md の実装メモ（nem.mac）

この文書は実装メモである（仕様ではない）。`docs/spec/packages.md` が、どの実装に基づくかを示す。

- 根拠: Sources/NemCore/Packages.swift（ヘッダの解析・要求の判定・package-load-list・機能の版）・Sources/NemScript/Scripting.swift `loadStartup`・`loadPackage`、同梱の packages.js、台本 26-packages、selftest の packagesTests。
- 出どころは nem.win の W-36（`docs/spec-packages.md`）。実装は提案から変わった所があり、nem.win の実装（`src/core/Packages.cpp`）に合わせた。
- 現状: 同梱の置き場は `Resources/modes/`（`Resources/scripts/` への改名は未了。S-79）。機能 `mode` の版は 1.0（`defineMajorMode` の `revert`・機能 `mode` 1.1・`*Packages*` の `g`・`r`・予約キーの `defineUnimplemented` は未反映。S-91）。
- 台本 `26-packages` は実行器の `setup.home`・`setup.args` が未実装なので、読み込みの順・`-q`・`package-load-list` は nem.mac の selftest で確かめている。
