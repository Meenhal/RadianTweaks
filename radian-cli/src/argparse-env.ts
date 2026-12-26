import specsText from "./argparse-specs.json" with { type: "text" };
import { type Environment, type Parsed, parseWith, type ParserSpec, terminalColumns } from "./argparse.ts";
import { cliVersion } from "./version.ts";

export type Constants = {
  max_timeout: string;
  max_timeout_shown: string;
  shared_value_flags: string[];
  shared_bool_flags: string[];
};

type Specs = {
  version: string;
  constants: Constants;
  parsers: Record<string, ParserSpec>;
};

export const ROOT = "radian";

let loaded: Specs | undefined;

function specs(): Specs {
  loaded ??= JSON.parse(specsText as unknown as string) as Specs;
  return loaded;
}

export function environment(): Environment {
  const all = specs();
  let columns: number | undefined;
  return {
    parser(prog: string): ParserSpec {
      const found = all.parsers[prog];
      if (found === undefined) throw new Error(`no argparse spec for ${prog}`);
      return found;
    },
    columns(): number {
      columns ??= terminalColumns();
      return columns;
    },
    text(text: string): string {
      return text.replaceAll(all.version, cliVersion());
    },
    maxTimeout: Number(all.constants.max_timeout),
    maxTimeoutShown: all.constants.max_timeout_shown,
  };
}

export function constants(): Constants {
  return specs().constants;
}

export function parseArgs(specName: string, argv: readonly string[]): Parsed {
  return parseWith(environment(), specName, argv);
}
