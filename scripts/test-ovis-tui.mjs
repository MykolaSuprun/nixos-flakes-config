import { spawn } from "node:child_process";

// The test core and terminal are created by the Nix check in a scratch home.
const [ovis, session] = process.argv.slice(2);
if (!ovis || !/^[a-z0-9-]+$/.test(session ?? "")) throw new Error("expected Ovis and a test session");

const child = spawn("script", ["-qefc", `${ovis} tui`, "/dev/null"], {
  stdio: ["pipe", "pipe", "pipe"],
});
let output = "";
let detached = false;
const timeout = setTimeout(() => {
  child.kill("SIGKILL");
  console.error("Timed out waiting for the Ovis TUI or its detach command.");
}, 20000);
const collect = (chunk) => {
  output += chunk.toString("utf8");
  if (!detached && output.includes("nixconf-ovis-check")) {
    detached = true;
    // The check supplies the user's Herdr config, where Ctrl+E is the prefix.
    child.stdin.write("\x05q");
  }
};
child.stdout.on("data", collect);
child.stderr.on("data", collect);
child.on("error", (error) => {
  clearTimeout(timeout);
  console.error(error);
  process.exitCode = 1;
});
child.on("close", (code) => {
  clearTimeout(timeout);
  if (code !== 0 || !detached || !output.includes(`detached from herdr-core session ${session}`)) {
    console.error(`Ovis TUI did not display and detach cleanly (exit ${code}).\n${output.slice(-4000)}`);
    process.exitCode = 1;
    return;
  }
  console.log("Ovis displayed the isolated core terminal and detached cleanly.");
});
