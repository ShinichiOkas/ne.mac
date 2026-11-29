// マウス: 上下に分けた下の窓をクリックで選び、2 行目の途中から 3 行目の途中までドラッグで選ぶ（座標は整数）
nem.keys("C-x h C-w");
nem.insert("first line of text\nsecond line here\nthird line there\nfourth\n");
nem.keys("C-x 2");
function m(kind, col, row) { nem.call("ui-mouse-event", {kind: kind, x: Math.round(4 + col * 7.8 + 2), y: Math.round(130 + 18 * row + 5)}); }
m("down", 7, 1); m("drag", 5, 2); m("up", 5, 2);
nem.message(JSON.stringify(nem.call("region", {})) + " / windows-selected-lower: " + JSON.stringify(nem.call("window-list", {}).map(w => w.selected)));
