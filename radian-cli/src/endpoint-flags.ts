export const PLACED_VALUE_FLAGS: readonly string[] = ["--port", "--session"];
const SHARED_VALUE_FLAGS: readonly string[] = ["--port", "--ws", "--data-dir", "--timeout", "--session"];
const BROWSE_LIKE = new Set(["browse", "notes", "repl"]);
/** Commands about the browser itself. Every other one is about a page. */
export const OWN: ReadonlySet<string> = new Set(["tabs", "groups", "apply", "windows", "commands", "run", "history", "pinned", "events", "on", "call", "methods", "mcp", "guide", "skills", "-h", "--help", "--help-all", "--version", "--skill"]);

function flagName(token: string): string {
  return token.includes("=") ? token.slice(0, token.indexOf("=")) : token;
}

function commandAt(argv: readonly string[]): number {
  let index = 0;
  while (index < argv.length) {
    const token = argv[index] as string;
    if (token === "--json") {
      index += 1;
      continue;
    }
    if (SHARED_VALUE_FLAGS.includes(flagName(token))) {
      if (!token.includes("=") && argv[index + 1] === "--") return argv.length;
      index += token.includes("=") ? 1 : 2;
      continue;
    }
    return index;
  }
  return argv.length;
}

function sessionAfterCommand(argv: string[], at: number): string[] {
  const moved: string[] = [];
  const kept: string[] = [];
  for (let position = 0; position < at; position += 1) {
    const token = argv[position] as string;
    if (flagName(token) !== "--session") {
      kept.push(token);
      continue;
    }
    moved.push(token);
    if (!token.includes("=") && position + 1 < at) {
      moved.push(argv[position + 1] as string);
      position += 1;
    }
  }
  if (moved.length === 0) return argv;
  return [...kept, argv[at] as string, ...moved, ...argv.slice(at + 1)];
}

/** Puts the word browse in front of a page command, which is how the rest of the program knows them. */
export function withBrowse(argv: string[]): string[] {
  const at = commandAt(argv);
  const command = argv[at];
  return command === undefined || OWN.has(command) || BROWSE_LIKE.has(command) ? argv : [...argv.slice(0, at), "browse", ...argv.slice(at)];
}

export function placeEndpointFlags(given: readonly string[]): string[] {
  const argv = [...given];
  const at = commandAt(argv);
  const command = argv[at];
  if (command === undefined) return argv;
  if (BROWSE_LIKE.has(command)) return sessionAfterCommand(argv, at);
  const out: string[] = [];
  for (let position = 0; position < argv.length; position += 1) {
    const token = argv[position] as string;
    if (token === "--") {
      out.push(...argv.slice(position));
      break;
    }
    const name = flagName(token);
    const placed = PLACED_VALUE_FLAGS.includes(name);
    const valueMissing = !token.includes("=") && (position + 1 >= argv.length || argv[position + 1] === "--");
    if (!placed || valueMissing) {
      out.push(token);
      continue;
    }
    if (!token.includes("=")) position += 1;
  }
  return out;
}

/** The command first, then the options that were in front of it. */
export function placedAfter(argv: readonly string[]): string[] {
  const at = commandAt(argv);
  return [...argv.slice(at, at + 1), ...argv.slice(0, at), ...argv.slice(at + 1)];
}

export function invokesOn(argv: readonly string[]): boolean {
  return argv[commandAt(argv)] === "on";
}
