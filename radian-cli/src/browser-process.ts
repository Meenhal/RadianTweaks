import { spawnSync } from "node:child_process";
import { purePath, uid } from "./paths.ts";

export type BrowserSeen = { running: false } | { running: true; uptime: number | null };

export type DataTarget = { readonly root: string; readonly isDefault: boolean };

export type ExactLaunch = { readonly args: readonly string[]; readonly env: readonly string[] };

export type Launch = string | ExactLaunch;

export type RadianProcess = { readonly pid: number; readonly uptime: number | null; readonly launch?: Launch | null };

export function elapsedSeconds(text: string): number | null {
  const match = /^(?:(?:(\d+)-)?(\d+):)?(\d+):(\d+)$/u.exec(text);
  if (match === null) return null;
  const [, days, hours, minutes, seconds] = match;
  return ((Number(days ?? 0) * 24 + Number(hours ?? 0)) * 60 + Number(minutes)) * 60 + Number(seconds);
}

export function youngest(ages: readonly (number | null)[]): BrowserSeen {
  if (ages.length === 0) return { running: false };
  if (ages.some((age) => age === null)) return { running: true, uptime: null };
  return { running: true, uptime: Math.min(...(ages as number[])) };
}

export function radianProcesses(listing: string): RadianProcess[] {
  const found: RadianProcess[] = [];
  for (const line of listing.split(/\r?\n/u)) {
    const row = /^\s*(\d+)\s+(\S+)\s+(\S+)\s+(.+)$/u.exec(line);
    if (!row?.[1] || Number(row[1]) === process.pid || row[2]?.startsWith("Z")) continue;
    const radian = { pid: Number(row[1]), uptime: elapsedSeconds(row[3] ?? "") };
    const command = row[4] ?? "";
    if (/\.app\/Contents\/MacOS\/[Rr]adian$/u.test(command)) found.push(radian);
  }
  return found;
}

const NAMES_DATA_DIR = /(?:^|\s)(?:--data-dir(?:=|\s+)|RADIAN_DATA_DIR=)/gu;

export function comparableDir(text: string): string {
  return purePath(text.replaceAll("\\", "/"));
}

function namedValues(rest: string): string[] {
  if (rest.startsWith('"')) {
    const end = rest.indexOf('"', 1);
    return end < 0 ? [] : [rest.slice(1, end)];
  }
  const values: string[] = [];
  for (let at = rest.indexOf(" "); at >= 0; at = rest.indexOf(" ", at + 1)) values.push(rest.slice(0, at));
  values.push(rest);
  return values;
}

function exactDataDirs(launch: ExactLaunch): string[] {
  const named: string[] = [];
  launch.args.forEach((arg, at) => {
    if (arg === "--data-dir" && at + 1 < launch.args.length) named.push(launch.args[at + 1] as string);
    else if (arg.startsWith("--data-dir=")) named.push(arg.slice("--data-dir=".length));
  });
  for (const entry of launch.env) if (entry.startsWith("RADIAN_DATA_DIR=")) named.push(entry.slice("RADIAN_DATA_DIR=".length));
  return named;
}

export function servesDataDir(launch: Launch | null | undefined, target: DataTarget): boolean {
  if (launch === null || launch === undefined) return target.isDefault;
  const wanted = comparableDir(target.root);
  if (typeof launch !== "string") {
    const named = exactDataDirs(launch);
    return named.length === 0 ? target.isDefault : named.some((value) => value !== "" && comparableDir(value) === wanted);
  }
  const named = [...launch.matchAll(NAMES_DATA_DIR)].map((found) => launch.slice(found.index + found[0].length));
  if (named.length === 0) return target.isDefault;
  return named.some((rest) => namedValues(rest).some((value) => value !== "" && comparableDir(value) === wanted));
}

const CHILD_PROCESS = /(?:^|\s)--type(?:=|\s)/u;

export function childProcess(launch: Launch | null): boolean {
  if (launch === null) return false;
  if (typeof launch === "string") return CHILD_PROCESS.test(launch);
  return launch.args.some((arg) => arg === "--type" || arg.startsWith("--type="));
}

export function seenFor(found: readonly RadianProcess[], target: DataTarget | undefined, youngerThan: number, launchOf: (radian: RadianProcess) => Launch | null): BrowserSeen {
  const ages: (number | null)[] = [];
  for (const radian of found) {
    if (radian.uptime === null || radian.uptime >= youngerThan) {
      ages.push(radian.uptime);
      continue;
    }
    const launch = launchOf(radian);
    if (childProcess(launch)) continue;
    ages.push(target === undefined || servesDataDir(launch, target) ? radian.uptime : Number.POSITIVE_INFINITY);
  }
  return ages.length === 0 && found.length > 0 ? { running: true, uptime: Number.POSITIVE_INFINITY } : youngest(ages);
}

function quiet(command: string, args: readonly string[], timeout: number): string | null {
  const result = spawnSync(command, args, { encoding: "utf8", timeout, windowsHide: true, stdio: ["ignore", "pipe", "ignore"] });
  return result.status === 0 ? result.stdout : null;
}

function launchLine(radian: RadianProcess): Launch | null {
  if (radian.launch !== undefined) return radian.launch;
  try {
    return quiet("/bin/ps", ["-E", "-ww", "-o", "command=", "-p", String(radian.pid)], 500)?.trim() ?? null;
  } catch {
    return null;
  }
}

export function browserSeen(target?: DataTarget, youngerThan = Number.POSITIVE_INFINITY): BrowserSeen {
  try {
    const listing = quiet("/bin/ps", ["-U", String(uid()), "-o", "pid=,stat=,etime=,comm="], 500);
    if (listing === null) return { running: false };
    const found = radianProcesses(listing);
    return found.length === 0 ? { running: false } : seenFor(found, target, youngerThan, launchLine);
  } catch {
    return { running: false };
  }
}
