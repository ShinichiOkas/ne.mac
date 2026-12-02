# display.md の根拠（実装のソースの対応）

この文書は実装メモである（仕様ではない）。`docs/spec/display.md` の各節が、どのソースに基づくかを示す。

## # 画面: 桁・折り返し・横スクロール・行番号・表の桁揃え

- 根拠: Sources/NemCore/Display.swift・Tables.swift、Sources/nem/FrameView.swift。selftest は Sources/nem-selftest/DisplayTests.swift

## §11 罫線

- 見本: `Tests/ui/fixtures/box-drawing.txt`（台本 `Tests/ui/box-drawing.js`）。

