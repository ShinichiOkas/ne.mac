// プロジェクトの種類と、M-x compile の既定のコマンド（ne に同梱。AD-5: 表は JS、根を探す・走らせる・エラーを読むのは Swift）
// 上から順に、根の目印を見る。command が関数なら根を受けてコマンドを返す（null ならこの種類ではない）。
// 自分の種類は ~/.ne/init.js で ne.defineProjectType を呼んで足す（同じ name なら置き換え）。

ne.defineProjectType({name: "swift", markers: ["Package.swift"], command: "swift build"});
ne.defineProjectType({name: "xcode", markers: ["*.xcworkspace", "*.xcodeproj"], command: "xcodebuild"});
ne.defineProjectType({name: "cargo", markers: ["Cargo.toml"], command: "cargo build"});
ne.defineProjectType({name: "go", markers: ["go.mod"], command: "go build ./..."});
ne.defineProjectType({
  name: "node", markers: ["package.json"],
  command: function (root) {
    let pkg = {};
    try { pkg = JSON.parse(ne.readFile(root + "/package.json") || "{}"); } catch (e) { return "npm run build"; }
    const scripts = pkg.scripts || {};
    const runner = ne.fileExists(root + "/pnpm-lock.yaml") ? "pnpm" : ne.fileExists(root + "/yarn.lock") ? "yarn" : "npm run";
    if (scripts.build) return runner + " build";
    if (scripts.test) return runner + " test";
    return "npm install";
  },
});
ne.defineProjectType({name: "gradle", markers: ["gradlew"], command: "./gradlew build"});
ne.defineProjectType({name: "cmake", markers: ["CMakeLists.txt"], command: "cmake -S . -B build && cmake --build build"});
ne.defineProjectType({name: "make", markers: ["Makefile", "makefile", "GNUmakefile"], command: "make"});
