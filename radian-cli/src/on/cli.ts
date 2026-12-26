import { parseArgs } from "../argparse-env.ts";
import { CommandIo } from "../cmdio.ts";
import { placedAfter } from "../endpoint-flags.ts";
import { runOn } from "./on.ts";

/** radian on EVENTS [options] -- PROGRAM: what's after -- is the program's, whatever it looks like. */
export async function serveOn(argv: string[]): Promise<number> {
  const io = new CommandIo();
  const cut = argv.indexOf("--");
  const program = cut < 0 ? undefined : argv.slice(cut + 1);
  const parsed = parseArgs("radian", placedAfter(cut < 0 ? argv : argv.slice(0, cut)));
  if (!parsed.ok) return io.settle(io.exitWith(parsed));
  const { values } = parsed;
  const text = (name: string) => {
    const value = values.get(name);
    return typeof value === "string" ? value : undefined;
  };
  const match = values.get("match");
  return runOn(io, {
    dataDir: text("data_dir"),
    events: text("events") ?? "",
    match: Array.isArray(match) ? match.filter((item): item is string => typeof item === "string") : [],
    timeout: Number(values.get("timeout")),
    idle: text("idle"),
    fullUrls: values.get("full_urls") === true,
    program,
  });
}
