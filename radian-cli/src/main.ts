import { writeSync } from "node:fs";
import { catchInterrupts } from "./control.ts";
import type { NotesArgv, ReplArgv } from "./browse/route.ts";
import { interruptsIgnored, LIBC_UNAVAILABLE, LibcUnavailable, loadLibc, writeWhole } from "./libc.ts";
import { HISTORY_ARGUMENT, SCRIPT_RUNNER_ARGUMENT } from "./own-arguments.ts";
import { abandonedOutput, settleStderr, toStderr } from "./printable.ts";
import { cliVersion } from "./version.ts";

const LOSSY = "\ufffd";
const ABANDONED_WRITE_GRACE_MS = 200;

let browseServed = false;

function fail(message: string, status: number): number {
  toStderr(`radian: ${message}\n`);
  return status;
}

async function serveBrowse(argv: string[], notes?: NotesArgv, repl?: ReplArgv): Promise<number> {
  browseServed = true;
  const [browse, paths] = await Promise.all([import("./browse/index.ts"), import("./paths.ts")]);
  if (!paths.pathsAreText()) return browse.refuseInvalidPaths(argv);
  if (repl !== undefined) return browse.serveRepl(repl);
  return notes === undefined ? browse.serveBrowse(argv) : browse.serveNotes(notes);
}

async function serve(argv: string[]): Promise<number> {
  const first = await serveOnce(argv);
  if (first !== undefined) return first;
  const { canonicalArgv, frontEndOutcome } = await import("./argparse-cli.ts");
  const expanded = canonicalArgv(argv);
  if (expanded !== undefined) {
    const again = await serveOnce(expanded);
    if (again !== undefined) return again;
  }
  const outcome = frontEndOutcome(argv);
  if (outcome.kind === "served") return (await import("./argparse-serve.ts")).serveArgparse(outcome.served, argv);
  return fail("unsupported argument syntax (see radian --help)", 2);
}

async function serveOnce(argv: string[]): Promise<number | undefined> {
  const { invokesBrowse, notesArgv, replArgv } = await import("./browse/route.ts");
  if (invokesBrowse(argv)) return serveBrowse(argv);
  const repl = replArgv(argv);
  if (repl !== undefined) return serveBrowse(argv, undefined, repl);
  const notes = notesArgv(argv);
  if (notes !== undefined) return serveBrowse(argv, notes);
  const [{ route, withArgparse }, paths, { parseCommand }] = await Promise.all([import("./route.ts"), import("./paths.ts"), import("./commands.ts")]);
  const chosen = await withArgparse(route(argv, parseCommand), argv);
  if (chosen.kind === "unmatched" || chosen.kind === "version") return undefined;
  if (!paths.pathsAreText()) return fail("environment paths and the working directory must be valid UTF-8 text", 1);
  if (chosen.kind === "on") return (await import("./on/cli.ts")).serveOn(argv);
  const { serveHelp, serveListing } = await import("./serve.ts");
  if (chosen.kind === "help") return serveHelp(argv, Boolean(chosen.all));
  if (chosen.kind === "command") return (await import("./runner.ts")).runCommand(chosen.route.command);
  if (chosen.kind === "tools") return (await import("./serve-command.ts")).serveCommand(chosen.command);
  if (chosen.kind === "argparse") return (await import("./argparse-serve.ts")).serveArgparse(chosen.served, argv);
  return serveListing(chosen.what, chosen.listing);
}

async function addonFailure(error: LibcUnavailable, argv: string[]): Promise<{ fd: number; text: string }> {
  const [{ invokesBrowse }, { jsonIntentOfArgv }] = await Promise.all([import("./browse/route.ts"), import("./browse/args.ts")]);
  if (!invokesBrowse(argv) || !jsonIntentOfArgv(argv)) return { fd: 2, text: `${error.message}\n` };
  return { fd: 1, text: `${JSON.stringify({ success: false, data: null, error: error.message, code: "internal_error" })}\n` };
}

const VALUE_FLAGS = new Set(["--port", "--ws", "--data-dir", "--timeout", "--session", "--max-output", "--profile", "--output", "-o"]);

/** Who is asking can be said before the command: --agent and --title. */
function takeCaller(argv: string[]): { argv: string[]; agent?: string; title?: string } {
  const out: string[] = [];
  const said: { agent?: string; title?: string } = {};
  let index = 0;
  for (; index < argv.length; index += 1) {
    const token = argv[index] as string;
    const [name, value] = token.split(/=(.*)/su) as [string, string | undefined];
    if (token === "--" || !token.startsWith("-")) break;
    if ((name === "--agent" || name === "--title") && (value !== undefined || index + 1 < argv.length)) {
      said[name === "--agent" ? "agent" : "title"] = value ?? (argv[(index += 1)] as string);
    } else {
      out.push(token);
      if (VALUE_FLAGS.has(token) && index + 1 < argv.length) out.push(argv[(index += 1)] as string);
    }
  }
  return { argv: [...out, ...argv.slice(index)], ...said };
}

async function main(given: string[]): Promise<number> {
  const { argv: taken, ...said } = takeCaller(given);
  let argv = taken;
  if (said.agent !== undefined || said.title !== undefined) (await import("./caller.ts")).setCallerOverride(said);
  if (argv[0] === "daemon") process.exit(await (await import("./browse/daemon/main.ts")).daemonMain(argv.slice(1)));
  if (argv.length === 1 && argv[0] === HISTORY_ARGUMENT) return (await import("./browsing.ts")).historyChild();
  if (argv.length === 2 && argv[0] === SCRIPT_RUNNER_ARGUMENT) return (await import("./browse/script/runner.ts")).runnerMain(argv[1] as string);
  const { placeEndpointFlags, withBrowse } = await import("./endpoint-flags.ts");
  argv = withBrowse(argv);
  try {
    loadLibc();
  } catch (error) {
    if (!(error instanceof LibcUnavailable)) throw error;
    const failure = await addonFailure(error, argv);
    try {
      writeSync(failure.fd, failure.text);
    } catch {}
    return LIBC_UNAVAILABLE;
  }
  if (argv.includes("mcp")) {
    const mcp = await import("./mcp/index.ts");
    const parsed = mcp.mcpArgv(argv);
    if (parsed !== undefined) process.exit(await mcp.mcpMain(parsed));
  }
  if (!interruptsIgnored()) catchInterrupts();
  if (argv.some((word) => word.includes(LOSSY))) {
    const recovered = (await import("./argv-bytes.ts")).rawArguments(given.length);
    if (recovered === undefined) return fail("command-line arguments contain non-UTF-8 bytes that could not be decoded", 2);
    argv = withBrowse(takeCaller(recovered).argv);
  }
  argv = placeEndpointFlags(argv);
  if (argv.length === 1 && argv[0] === "--version") {
    try {
      writeWhole(1, Buffer.from(`radian ${cliVersion()}\n`));
    } catch (error) {
      return (await import("./printable.ts")).versionWriteFailed(error);
    }
    return 0;
  }
  return serve(argv);
}

const status = settleStderr(await main(process.argv.slice(2)));
process.exitCode = status;
if (abandonedOutput()) setTimeout(() => process.exit(status), ABANDONED_WRITE_GRACE_MS).unref();
else if (browseServed) process.exit(status);
