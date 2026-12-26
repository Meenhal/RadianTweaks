import { abandonWork, toStderr } from "../printable.ts";
import { cliVersion } from "../version.ts";
import { exitOf, processStatus, textOf } from "./answer.ts";
import { hasHelpFlag, hoist, hoistFailure, jsonIntent, jsonIntentOfArgv, splitGlobals, truthy, Usage } from "./args.ts";
import { codeJsonAnswer, decorateFailure } from "./answer-codes.ts";
import { BrowseError, PythonCrash } from "./errors.ts";
import { Interrupted } from "./exchange.ts";
import { Printer } from "./output.ts";
import type { NotesArgv, ReplArgv } from "./route.ts";
import { PathError } from "./paths.ts";
import { type Value } from "../json.ts";
import { Secrets } from "../redact.ts";
import { renderError } from "./render.ts";
import { environmentIsText, Refused } from "./request.ts";
import { roundTrip } from "./serve.ts";
import { saveAnswer } from "./save-answer.ts";
import { AS_TEXT, takeOut } from "./outfile.ts";
import { Usage as DaemonUsage } from "./daemon-errors.ts";
import { pythonStdioErrors } from "./stdio.ts";
import { canonical } from "./engine/command.ts";
import { OWN } from "../endpoint-flags.ts";
import { SKIPPED } from "./daemon/names.ts";
import { closest } from "./suggest.ts";
import { KNOWN_COMMANDS } from "./tables.ts";

const HELP_WORDS = ["help", "--help", "-h", "--help-all"];
const CLOSED = 141;
const INTERRUPTED = 130;
const INTERNAL_ERROR = "internal_error";

type Outcome = { status: number | bigint; crash?: PythonCrash | undefined };

function printError(error: BrowseError, asJson: boolean, secrets: Secrets, printer: Printer): number {
  const { out, err } = renderError(error, asJson, secrets);
  printer.out(out);
  printer.err(err);
  return error.exit;
}

export function sayInterrupted(printer: Printer, asJson: boolean): void {
  if (asJson) printer.out(renderError(new BrowseError("interrupted", INTERRUPTED, "interrupted"), true, new Secrets()).out);
  else printer.err("✗ interrupted\n");
}

function sayCrash(printer: Printer, crash: PythonCrash, asJson: boolean): number {
  if (!asJson || printer.stopped) return printer.sayCrash(crash);
  printer.out(renderError(new BrowseError(crash.line, 1, INTERNAL_ERROR), true, new Secrets()).out);
  return printer.stopped ? printer.sayCrash(crash) : 1;
}

function invalidReply(answer: Map<string, Value>, secrets: Secrets): PythonCrash | undefined {
  for (const key of ["out", "err"]) {
    const text = textOf(answer.get(key), secrets.known());
    if (text instanceof PythonCrash) return text;
  }
  const status = exitOf(answer.get("exit"));
  return status instanceof PythonCrash ? status : undefined;
}

function printAnswer(answer: Map<string, Value>, secrets: Secrets, printer: Printer, asJson: boolean, command: string): Outcome {
  const invalid = asJson ? invalidReply(answer, secrets) : undefined;
  if (invalid !== undefined) {
    return { status: 1, crash: invalid };
  }
  if (asJson) codeJsonAnswer(answer, command);
  decorateFailure(answer, command);
  for (const [key, stream] of [["out", 1], ["err", 2]] as const) {
    const text = textOf(answer.get(key), secrets.known());
    if (text instanceof PythonCrash) return { status: 1, crash: text };
    const shown = text === "" ? "" : secrets.redact(text);
    if (stream === 1) printer.out(shown);
    else printer.err(shown);
    if (printer.stopped) {
      if (stream === 1 && printer.closed && printer.crash === undefined) printer.errAfterClosed(closedNotice(answer, secrets));
      return { status: printer.closed ? CLOSED : 1, crash: printer.crash };
    }
  }
  const status = exitOf(answer.get("exit"));
  return status instanceof PythonCrash ? { status: 1, crash: status } : { status };
}

function closedNotice(answer: Map<string, Value>, secrets: Secrets): string {
  const text = textOf(answer.get("err"), secrets.known());
  return typeof text === "string" && text !== "" ? secrets.redact(text) : "";
}

async function run(browse: string[], printer: Printer): Promise<Outcome> {
  let parsed;
  try {
    parsed = splitGlobals(browse);
  } catch (error) {
    if (!(error instanceof Usage)) throw error;
    printError(new BrowseError(error.message, 1, undefined, "usage_error"), jsonIntent(browse), new Secrets(), printer);
    return { status: 1 };
  }
  const { found, rest } = parsed;
  const asJson = Boolean(found.flag("json")) || truthy(process.env.AGENT_BROWSER_JSON);
  const helpAll = rest[0] === "--help-all" || (rest[0] === "help" && (rest[1] === "--all" || rest[1] === "--help-all"));
  const help = helpAll
    ? "--all"
    : rest.length === 0 || HELP_WORDS.includes(rest[0] as string)
      ? rest[1]
      : hasHelpFlag(rest) && !["--version", "-V"].includes(rest[0] as string)
        ? rest[0]
        : null;
  if (help !== null) {
    const { commandHelp } = await import("./help.ts");
    printer.out(`${commandHelp(helpAll ? undefined : help, helpAll)}\n`);
    return { status: printer.closed ? CLOSED : 0, crash: printer.crash };
  }
  if (!rest[0]?.startsWith("-") && !KNOWN_COMMANDS.includes(canonical(rest[0] as string))) {
    const guess = closest(rest[0] as string, [...KNOWN_COMMANDS.filter((known) => !Object.hasOwn(SKIPPED, known)), ...OWN]);
    const hint = guess === undefined ? "Run `radian --help`" : `Did you mean \`radian ${guess}\`? Run \`radian --help\` for the rest`;
    return { status: printError(new BrowseError(`Unknown command: ${rest[0]}. ${hint}`, 1, undefined, "unknown_command"), asJson, new Secrets(), printer) };
  }
  if (rest[0] === "--version" || rest[0] === "-V") {
    printer.out(`radian ${cliVersion()}\n`);
    return { status: printer.closed ? CLOSED : 0, crash: printer.crash };
  }
  let taken: [string[], string | null];
  try {
    taken = takeOut(browse, rest[0]);
  } catch (error) {
    if (!(error instanceof DaemonUsage)) throw error;
    printer.err(`✗ ${error.message}\n`);
    return { status: 1 };
  }
  const [stripped, outPath] = taken;
  const secrets = new Secrets();
  if (rest[0] === "stdio") {
    if (rest.length > 1) return { status: printError(new BrowseError("Usage: radian [options] stdio", 1, undefined, "usage_error"), asJson, secrets, printer) };
    try {
      const { runStdio } = await import("./stdio-client.ts");
      return { status: await runStdio(found, secrets) };
    } catch (error) {
      if (error instanceof BrowseError) return { status: printError(error, asJson, secrets, printer) };
      if (error instanceof Usage) return { status: printError(new BrowseError(error.message, 1, undefined, "usage_error"), asJson, secrets, printer) };
      if (error instanceof Refused) return { status: printError(new BrowseError(error.message, 1, undefined, "invalid_name"), asJson, secrets, printer) };
      if (error instanceof PathError) return { status: printError(new BrowseError(error.message), asJson, secrets, printer) };
      throw error;
    }
  }
  try {
    if (outPath !== null) {
      const given = canonical(rest[0] as string);
      const command = given === "repl" ? "script" : given;
      const again = splitGlobals(AS_TEXT.includes(command) ? [...stripped, "--max-output", "0"] : ["--json", ...stripped]);
      again.found.flags.set("out_only", true);
      if (command === "read") again.found.flags.set("out_body", true);
      const answer = await roundTrip(again.found, again.rest, secrets);
      return saveAnswer(answer, secrets, printer, command, outPath);
    }
    const answer = await roundTrip(found, rest, secrets);
    return printAnswer(answer, secrets, printer, asJson, rest[0] as string);
  } catch (error) {
    if (error instanceof PythonCrash) return { status: 1, crash: error };
    if (error instanceof Interrupted) {
      abandonWork();
      sayInterrupted(printer, asJson);
      return { status: INTERRUPTED };
    }
    if (error instanceof BrowseError) return { status: printError(error, asJson, secrets, printer) };
    if (error instanceof Usage) return { status: printError(new BrowseError(error.message, 1, undefined, "usage_error"), asJson, secrets, printer) };
    if (error instanceof Refused) return { status: printError(new BrowseError(error.message, 1, undefined, "invalid_name"), asJson, secrets, printer) };
    if (error instanceof PathError) return { status: printError(new BrowseError(error.message), asJson, secrets, printer) };
    throw error;
  }
}

function failEnvironment(asJson: boolean, why: string): number {
  const printer = new Printer("strict");
  const status = printError(new BrowseError(why, 1, "invalid_value"), asJson, new Secrets(), printer);
  return status;
}

export function refuseInvalidPaths(argv: string[]): number {
  return failEnvironment(jsonIntentOfArgv(argv), "environment paths and the working directory must be valid UTF-8 text");
}

export async function serveBrowse(argv: string[]): Promise<number> {
  const browse = hoist(argv);
  if (browse === undefined) {
    const failure = hoistFailure(argv);
    toStderr(failure.text);
    return failure.status;
  }
  return serveHoisted(browse);
}

export async function serveNotes(notes: NotesArgv): Promise<number> {
  return serveHoisted(["notes", ...notes.hoisted, ...notes.rest]);
}

export async function serveRepl(repl: ReplArgv): Promise<number> {
  const joined = [...repl.hoisted, "repl", ...repl.rest];
  let endpointPrefix: string[] = [];
  try {
    const parsed = splitGlobals(joined);
    if (!parsed.found.namesEndpoint()) {
      if (process.env.RADIAN_WS) endpointPrefix = ["--ws", process.env.RADIAN_WS];
      else if (process.env.RADIAN_PORT) endpointPrefix = ["--port", process.env.RADIAN_PORT];
    }
  } catch {}
  return serveHoisted([...endpointPrefix, ...joined]);
}

async function serveHoisted(browse: string[]): Promise<number> {
  if (!environmentIsText()) {
    return failEnvironment(jsonIntent(browse), "environment variables for radian must be valid UTF-8 text");
  }
  const errors = pythonStdioErrors();
  if (errors === undefined) {
    return failEnvironment(jsonIntent(browse), "radian needs a UTF-8 locale (set LC_ALL=C.UTF-8 or LANG=en_US.UTF-8)");
  }
  const printer = new Printer(errors);
  const outcome = await run(browse, printer);
  if (printer.closed && outcome.crash === undefined) {
    return CLOSED;
  }
  let exit = typeof outcome.status === "bigint" ? processStatus(outcome.status) : outcome.status;
  if (outcome.crash !== undefined) exit = sayCrash(printer, outcome.crash, jsonIntent(browse));
  return exit;
}
