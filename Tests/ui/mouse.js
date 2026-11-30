// マウス: 上下に分けた下の窓をクリックで選び、2 行目の途中から 3 行目の途中までドラッグで選ぶ（座標は整数）。
// 既定の大きさ 900x600 で流す（窓は上下 288 ずつ・桁の幅 約 8.04・行の高さ 18）。
// 期待: region は active で start 26・end 41、選んでいる窓は下（[false,true]）
nem.keys("C-x h C-w");
nem.insert("first line of text\nsecond line here\nthird line there\nfourth\n");
nem.keys("C-x 2");
function m(kind, col, row) { nem.call("ui-mouse-event", {kind: kind, x: Math.round(4 + col * 8.04 + 2), y: Math.round(288 + 18 * row + 5)}); }
m("down", 7, 1); m("drag", 5, 2); m("up", 5, 2);
const r = nem.call("region", {});
nem.message("active=" + r.active + " start=" + r.start + " end=" + r.end + " selected=" + JSON.stringify(nem.call("window-list", {}).map(w => w.selected)));
