import { arrange, type CommandSpec, optionNames, type Parsed, parseStrict, SHARED_VALUE_FLAGS } from "./cmdline.ts";
import type { Said } from "./deliver.ts";

export type CommandRoute = {
  label: string;
  command: string;
  subcommand?: string;
  allowedFlags: string[];
  usage?: string;
  run?: () => Promise<Said>;
  json: boolean;
};

function text(parsed: Parsed, key: string): string | undefined {
  const value = parsed.get(key);
  return typeof value === "string" ? value : undefined;
}

function list(parsed: Parsed, key: string): string[] {
  const value = parsed.get(key);
  return Array.isArray(value) ? value : [];
}

function jsonRequested(argv: readonly string[]): boolean {
  const end = argv.indexOf("--");
  return (end < 0 ? argv : argv.slice(0, end)).includes("--json");
}

type Entry = {
  path: string[];
  spec: CommandSpec;
  run: (parsed: Parsed) => Promise<Said>;
};

const ENTRIES: Entry[] = [
  {
    path: ["skills", "install"],
    spec: { options: [{ name: "--replace", dest: "replace", kind: "flag" }] },
    run: async (parsed) => (await import("./skills.ts")).install(parsed.get("replace") === true),
  },
  {
    path: ["skills", "get"],
    spec: { options: [{ name: "--full", dest: "full", kind: "flag" }] },
    run: async (parsed) => (await import("./skills.ts")).printSkill(parsed.get("full") === true),
  },
];

const PINNED_SPEC: CommandSpec = {
  options: [
    { name: "--json", dest: "json", kind: "flag" },
    { name: "--data-dir", dest: "data_dir", kind: "value" },
  ],
};

const HISTORY_SPEC: CommandSpec = {
  options: [
    { name: "--days", dest: "days", kind: "value", type: "float" },
    { name: "--limit", dest: "limit", kind: "value", type: "int" },
    { name: "--profile", dest: "profile", kind: "value" },
    { name: "--domains", dest: "domains", kind: "flag" },
    { name: "--json", dest: "json", kind: "flag" },
    { name: "--data-dir", dest: "data_dir", kind: "value" },
  ],
};

function browsingEntry(command: "pinned" | "history", spec: CommandSpec): Entry {
  return {
    path: [command],
    spec,
    run: async (parsed) => {
      const [{ runBrowsing }, { call, ControlFailure }] = await Promise.all([import("./browsing-cli.ts"), import("./control.ts")]);
      // Radian brings the files these read up to date. If it can't be reached, they say so.
      try {
        await call(text(parsed, "data_dir"), "files.update", undefined);
      } catch (error) {
        if (error instanceof ControlFailure && error.failure.kind === "method" && error.failure.code === "agents_apart") return { status: 1, out: [], err: [`radian ${command}: ${error.failure.message}`] };
      }
      const days = parsed.get("days");
      const limit = parsed.get("limit");
      return runBrowsing({
        command,
        json: parsed.get("json") === true,
        dataDir: text(parsed, "data_dir"),
        days: typeof days === "number" ? days : 1,
        limit: typeof limit === "bigint" ? limit : 200n,
        profile: text(parsed, "profile"),
        domains: parsed.get("domains") === true,
      });
    },
  };
}

ENTRIES.push(browsingEntry("pinned", PINNED_SPEC), browsingEntry("history", HISTORY_SPEC));

ENTRIES.push({
  path: ["guide"],
  spec: { options: [], positional: "topic" },
  run: async (parsed) => (await import("./skills.ts")).printGuide(list(parsed, "topic")[0]),
});

function withSkillFlag(argv: readonly string[]): readonly string[] {
  let index = 0;
  while (index < argv.length) {
    const token = argv[index] as string;
    const name = token.split("=")[0] as string;
    if (SHARED_VALUE_FLAGS.includes(name)) index += token.includes("=") ? 1 : 2;
    else if (token === "--json") index += 1;
    else break;
  }
  if (argv[index] !== "--skill") return argv;
  return [...argv.slice(0, index), "skills", "get", ...argv.slice(index + 1)];
}

export function commandRoute(given: readonly string[]): CommandRoute | undefined {
  const argv = withSkillFlag(given);
  for (const entry of ENTRIES) {
    const allowedFlags = optionNames(entry.spec);
    const arranged = arrange(argv, entry.path, allowedFlags);
    if (arranged === undefined) continue;
    const [command, subcommand] = entry.path as [string, string | undefined];
    const base = { label: entry.path.join(" "), command, allowedFlags, json: jsonRequested(given) };
    const named = subcommand === undefined ? base : { ...base, subcommand };
    if (arranged.kind === "usage") {
      if (arranged.message.endsWith("needs a value")) return undefined;
      return { ...named, usage: arranged.message };
    }
    const parsed = parseStrict([...arranged.hoisted, ...arranged.rest], entry.spec);
    if (parsed === undefined) return undefined;
    return { ...named, run: () => entry.run(parsed) };
  }
  return undefined;
}
