ne.defineCommand("hanoi", function(args) {
    const numDisks = args && args.numDisks !== undefined ? args.numDisks : 3;
    const bufferName = "*Hanoi*";
    const delay = 300;
    let moveCount = 0;

    ne.call("switch-to-buffer", {name: bufferName});
    ne.call("erase-buffer", {});

    const state = {
        pegs: [[], [], []],
        numDisks: numDisks
    };

    for (let i = numDisks; i > 0; i--) {
        state.pegs[0].push(i);
    }

    function draw() {
        const width = numDisks * 2 + 1;
        let lines = [];
        for (let r = numDisks - 1; r >= 0; r--) {
            let row = "";
            for (let p = 0; p < 3; p++) {
                const disk = state.pegs[p][r];
                if (disk) {
                    const dWidth = disk * 2 + 1;
                    const side = (width - dWidth) / 2;
                    row += " ".repeat(side) + "=".repeat(dWidth) + " ".repeat(side) + "  ";
                } else {
                    const side = (width - 1) / 2;
                    row += " ".repeat(side) + "|" + " ".repeat(side) + "  ";
                }
            }
            lines.push(row);
        }
        
        const base = " ".repeat(Math.floor(width / 2)) + "_" + " ".repeat(Math.floor(width / 2));
        lines.push(base + "  " + base + "  " + base);
        lines.push("   Peg 1       Peg 2       Peg 3");
        
        ne.call("erase-buffer", {});
        ne.insert(lines.join("\n"));
    }

    function move(from, to) {
        const disk = state.pegs[from].pop();
        state.pegs[to].push(disk);
        moveCount++;
        draw();
    }

    function runSolve(n, from, to, aux, callback) {
        if (n === 0) {
            callback();
            return;
        }
        runSolve(n - 1, from, aux, to, function() {
            ne.setTimeout(function() {
                move(from, to);
                runSolve(n - 1, aux, to, from, callback);
            }, delay);
        });
    }

    draw();
    runSolve(numDisks, 0, 2, 1, function() {
        ne.message("Hanoi completed in " + moveCount + " moves.");
    });
});
