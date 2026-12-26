import type { CommandRoute } from "./commands.ts";
import type { Served } from "./argparse-cli.ts";
import { invokesOn } from "./endpoint-flags.ts";
import { emptyListing, type Kind, type Listing } from "./listing.ts";
import { type CommandRoute as ToolsRoute, commandRoute } from "./commands-e.ts";

export type Route =
  | { kind: "version" }
  | { kind: "help"; all?: boolean }
  | { kind: "listing"; what: Kind; listing: Listing }
  | { kind: "command"; route: CommandRoute }
  | { kind: "tools"; command: ToolsRoute }
  | { kind: "argparse"; served: Served }
  | { kind: "unmatched" }
  | { kind: "on" };

const U64_MAX = (1n << 64n) - 1n;
const PY_INT_MAX_STR_DIGITS = 4300;
const KINDS: readonly string[] = ["tabs", "groups", "windows", "commands"];

class Cursor {
  index = 0;
  constructor(readonly argv: string[]) {}

  valueOf(name: string): string | undefined {
    const token = this.argv[this.index] ?? "";
    if (token.startsWith(`${name}=`)) {
      this.index += 1;
      return token.slice(name.length + 1);
    }
    if (token !== name) return undefined;
    const value = this.argv[this.index + 1];
    if (value === undefined || value.startsWith("-")) return undefined;
    this.index += 2;
    return value;
  }
}

export function route(argv: string[], commands?: (argv: string[]) => CommandRoute | undefined): Route {
  const parsed = parseRoute(argv);
  if (parsed.kind === "unmatched" && commands !== undefined) {
    const found = commands(argv);
    if (found !== undefined) return { kind: "command", route: found };
  }
  return parsed;
}

export async function withArgparse(chosen: Route, argv: string[]): Promise<Route> {
  if (chosen.kind !== "unmatched") return chosen;
  const outcome = (await import("./argparse-cli.ts")).frontEndOutcome(argv);
  return outcome.kind === "served" ? { kind: "argparse", served: outcome.served } : chosen;
}

function same(argv: string[], words: string[]): boolean {
  return argv.length === words.length && argv.every((word, index) => word === words[index]);
}

export function parseRoute(argv: string[]): Route {
  if (same(argv, ["--version"])) return { kind: "version" };
  if (same(argv, ["--help-all"])) return { kind: "help", all: true };
  if (argv.length === 0 || same(argv, ["--help"]) || same(argv, ["-h"])) return { kind: "help" };
  if (invokesOn(argv)) return { kind: "on" };
  const tools = commandRoute(argv);
  if (tools !== undefined) return { kind: "tools", command: tools };
  const listing = emptyListing();
  const cursor = new Cursor(argv);
  let kind: Kind | undefined;
  while (kind === undefined) {
    const token = argv[cursor.index];
    if (token === undefined) return { kind: "unmatched" };
    if (token === "--json") {
      listing.json = true;
      cursor.index += 1;
      continue;
    }
    const dataDir = cursor.valueOf("--data-dir");
    if (dataDir !== undefined) {
      listing.dataDir = dataDir;
      continue;
    }
    if (!KINDS.includes(token)) return { kind: "unmatched" };
    kind = token as Kind;
  }
  cursor.index += 1;
  const tabs = kind === "tabs";
  const picks = kind === "tabs" || kind === "groups";
  while (cursor.index < argv.length) {
    const token = argv[cursor.index];
    if (token === "--json") listing.json = true;
    else if (token === "--flat" && tabs) listing.flat = true;
    else if (token === "--usage" && tabs) listing.usage = true;
    else {
      const dataDir = cursor.valueOf("--data-dir");
      if (dataDir !== undefined) {
        listing.dataDir = dataDir;
        continue;
      }
      if (picks) {
        const window = cursor.valueOf("--window");
        if (window !== undefined) {
          listing.window = window;
          continue;
        }
        const profile = cursor.valueOf("--profile");
        if (profile !== undefined) {
          listing.profile = profile;
          continue;
        }
      }
      if (tabs) {
        const pid = cursor.valueOf("--pid");
        if (pid !== undefined) {
          if (!/^[0-9]+$/.test(pid) || pid.length > PY_INT_MAX_STR_DIGITS || BigInt(pid) > U64_MAX) return { kind: "unmatched" };
          listing.pid = BigInt(pid);
          continue;
        }
      }
      return { kind: "unmatched" };
    }
    cursor.index += 1;
  }
  return { kind: "listing", what: kind, listing };
}
