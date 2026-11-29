ne.defineCommand("hanoi", function(args) {
    const numDisks = args && args.disks ? args.disks : 3;
    const pegs = [[], [], []];
    for (let i = numDisks; i > 0; i--) {
        pegs[0].push(i);
    }

    const bufferName = "*Hanoi*";
    
    function draw() {
        let output = "";
        const height = numDisks;
        for (let r = height - 1; r >= 0; r--) {
            let line = "";
            for (let p = 0; p < 3; p++) {
                const disk = pegs[p][r];
                if (disk) {
                    const width = disk;
                    const padding = " ".repeat(Math.max(0, 3 - width));
                    const diskStr = "=".repeat(width * 2);
                    line += padding + diskStr + padding + "  ";
                } else {
                    line += "   |   " + "  ";
                }
            }
            output += line + "\n";
        }
        output += "  Peg 0   Peg 1   Peg 2  \n";
        ne.setBufferText(bufferName, output);
    }

    let steps = 0;
    function move(n, from, to, aux) {
        if (n === 0) return;
        move(n - 1, from, aux, to);
        
        const disk = pegs[from].pop();
        pegs[to].push(disk);
        steps++;
        
        draw();
        
        return new Promise(resolve => {
            ne.setTimeout(() => {
                move(n - 1, aux, to, from).then(resolve);
            }, 500);
        });
    }

    // Initial draw
    draw();
    ne.call("switch-to-buffer", {name: bufferName});

    // We need to wrap the recursive move in a way that handles the async sequence
    // Since ne.setTimeout is available, we'll use a helper.
    
    async function runHanoi() {
        await solve(numDisks, 0, 2, 1);
        ne.message(`Hanoi finished in ${steps} steps.`);
    }

    async function solve(n, from, to, aux) {
        if (n === 0) return;
        await solve(n - 1, from, aux, to);
        
        const disk = pegs[from].pop();
        pegs[to].push(disk);
        steps++;
        draw();
        
        await new Promise(resolve => {
            ne.setTimeout(resolve, 500);
        });
        
        await solve(n - 1, aux, to, from);
    }

    runHanoi();
});
