import { type Environment, type Exit, helpWith, parseWith, type ParserSpec } from "./argparse.ts";
import { constants, environment, ROOT } from "./argparse-env.ts";

export type Served = Exit & { printedHelp: boolean; raisedByCli: boolean };

export type Outcome =
  | { kind: "served"; served: Served }
  | { kind: "elsewhere" };

class UsageError extends Error {}

function takeShared(argv: readonly string[], start: number, into: string[]): number {
  const { shared_value_flags: valued, shared_bool_flags: bare } = constants();
  let index = start;
  while (index < argv.length) {
    const token = argv[index] as string;
    const name = token.split("=")[0] as string;
    if (valued.includes(name)) {
      if (token.includes("=")) {
        into.push(token);
        index += 1;
        continue;
      }
      if (index + 1 >= argv.length) throw new UsageError(`${name} needs a value`);
      into.push(token, argv[index + 1] as string);
      index += 2;
      continue;
    }
    if (bare.includes(token)) {
      into.push(token);
      index += 1;
      continue;
    }
    break;
  }
  return index;
}

function flagNames(flags: readonly string[]): string[] {
  return flags.filter((token) => token.startsWith("--")).map((token) => token.split("=")[0] as string);
}

function subcommands(spec: ParserSpec): Map<string, string> {
  return new Map(spec.actions.find((action) => action.kind === "parsers")?.parsers ?? []);
}

function optionStrings(spec: ParserSpec): string[] {
  return spec.actions.flatMap((action) => action.option_strings);
}

function arrange(env: Environment, argv: readonly string[]): { path: string[]; hoisted: string[]; rest: string[] } {
  const path: string[] = [];
  const hoisted: string[] = [];
  let index = 0;
  let current = env.parser(ROOT);
  for (let choices = subcommands(current); choices.size > 0; choices = subcommands(current)) {
    index = takeShared(argv, index, hoisted);
    const word = argv[index];
    const prog = word === undefined ? undefined : choices.get(word);
    if (word === undefined || prog === undefined) break;
    path.push(word);
    current = env.parser(prog);
    index += 1;
  }
  return { path, hoisted, rest: argv.slice(index) };
}

function leaf(env: Environment, path: readonly string[]): ParserSpec[] {
  const chain = [env.parser(ROOT)];
  for (const name of path) chain.push(env.parser(subcommands(chain[chain.length - 1] as ParserSpec).get(name) as string));
  return chain;
}

function beforeProgram(argv: string[]): string[] {
  return argv[0] === "on" && argv.includes("--") ? argv.slice(0, argv.indexOf("--")) : argv;
}

function served(exit: Exit, printedHelp = false, raisedByCli = false): Outcome {
  return { kind: "served", served: { ...exit, printedHelp, raisedByCli } };
}

function complaint(message: string): Outcome {
  return served({ status: 2, stdout: "", stderr: `radian: ${message}\n` }, false, true);
}

export function frontEndOutcome(given: readonly string[]): Outcome {
  const env = environment();
  let argv = [...given];
  if (argv.length === 1 && argv[0] === "--version") return { kind: "elsewhere" };
  const leading: string[] = [];
  let index: number;
  try {
    index = takeShared(argv, 0, leading);
  } catch (error) {
    if (error instanceof UsageError) return complaint(error.message);
    throw error;
  }
  const command = argv[index];
  if (command === "--skill") argv = [...argv.slice(0, index), "skills", "get", ...argv.slice(index + 1)];
  if (command === "browse" || command === "notes") return { kind: "elsewhere" };
  let arranged: { path: string[]; hoisted: string[]; rest: string[] };
  try {
    arranged = arrange(env, argv);
  } catch (error) {
    if (error instanceof UsageError) return complaint(error.message);
    throw error;
  }
  const { path, hoisted, rest } = arranged;
  if (path.length > 0) {
    const takes = optionStrings(leaf(env, path).at(-1) as ParserSpec);
    for (const name of flagNames(hoisted)) if (!takes.includes(name)) return complaint(`${path.join(" ")} doesn't take ${name}`);
  }
  const first = rest[0];
  if (path.length === 0 && first !== undefined && !first.startsWith("-")) {
    return complaint(`unknown command '${first}' (see radian --help)`);
  }
  const parseArgv = beforeProgram(path.length > 0 ? [...path, ...hoisted, ...rest] : [...rest]);
  const parsed = parseWith(env, ROOT, parseArgv);
  if (!parsed.ok) return served(parsed);
  const chosen = parsed.values.get("command") ?? null;
  if (chosen === null) return served({ status: 0, stdout: helpWith(env, ROOT), stderr: parsed.stderr }, true);
  if (chosen === "skills" && (parsed.values.get("skills_command") ?? null) === null) {
    const help = parseWith(env, ROOT, ["skills", "--help"]);
    if (!help.ok) return served({ ...help, stderr: parsed.stderr + help.stderr });
  }
  return { kind: "elsewhere" };
}

export function canonicalArgv(given: readonly string[]): string[] | undefined {
  const env = environment();
  let arranged: { path: string[]; hoisted: string[]; rest: string[] };
  try {
    arranged = arrange(env, [...given]);
  } catch {
    return undefined;
  }
  if (arranged.path.length === 0) return undefined;
  const takes = optionStrings(leaf(env, arranged.path).at(-1) as ParserSpec).filter((name) => name.startsWith("--"));
  let changed = false;
  let ended = false;
  const argv = given.map((token) => {
    if (ended || !token.startsWith("--") || token === "--") {
      if (token === "--") ended = true;
      return token;
    }
    const equals = token.indexOf("=");
    const name = equals < 0 ? token : token.slice(0, equals);
    if (takes.includes(name)) return token;
    const matches = takes.filter((option) => option.startsWith(name));
    if (matches.length !== 1) return token;
    changed = true;
    return `${matches[0]}${equals < 0 ? "" : token.slice(equals)}`;
  });
  return changed ? argv : undefined;
}
