// プロジェクトの種類と、M-x compile の既定のコマンド（nem に同梱。AD-5: 表は JS、根を探す・走らせる・エラーを読むのは Swift）
// 上から順に、根の目印を見る。command が関数なら根を受けてコマンドを返す（null ならこの種類ではない）。
// 自分の種類は ~/.nem/init.js で nem.defineProjectType を呼んで足す（同じ name なら置き換え）。

nem.defineProjectType({name: "swift", markers: ["Package.swift"], command: "swift build"});
nem.defineProjectType({name: "xcode", markers: ["*.xcworkspace", "*.xcodeproj"], command: "xcodebuild"});
nem.defineProjectType({name: "cargo", markers: ["Cargo.toml"], command: "cargo build"});
nem.defineProjectType({name: "go", markers: ["go.mod"], command: "go build ./..."});
nem.defineProjectType({
  name: "node", markers: ["package.json"],
  command: function (root) {
    let pkg = {};
    try { pkg = JSON.parse(nem.readFile(root + "/package.json") || "{}"); } catch (e) { return "npm run build"; }
    const scripts = pkg.scripts || {};
    const runner = nem.fileExists(root + "/pnpm-lock.yaml") ? "pnpm" : nem.fileExists(root + "/yarn.lock") ? "yarn" : "npm run";
    if (scripts.build) return runner + " build";
    if (scripts.test) return runner + " test";
    return "npm install";
  },
});
nem.defineProjectType({name: "gradle", markers: ["gradlew"], command: "./gradlew build"});
nem.defineProjectType({name: "cmake", markers: ["CMakeLists.txt"], command: "cmake -S . -B build && cmake --build build"});
nem.defineProjectType({name: "make", markers: ["Makefile", "makefile", "GNUmakefile"], command: "make"});
