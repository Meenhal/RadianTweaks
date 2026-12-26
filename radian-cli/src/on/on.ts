import { cachedCaller } from "../caller.ts";
import type { CommandIo } from "../cmdio.ts";
import { Float, type JsonObject, object, type Value } from "../json.ts";
import { inert, toStderr } from "../printable.ts";
import { socketFile } from "../control.ts";
import { checkEvents, EventNameError, isIdleEvent, NAMED_ONLY_EVENTS, TAB_IDLE_EVENTS } from "../events.ts";
import { connectStream, MethodError, type StreamConnection, Unreachable } from "../stream.ts";
import { matches, parse as parsePattern, PatternError, type Spec, split } from "../urlmatch.ts";
import { strOf } from "../util/repr.ts";
import { parseDuration, ValueProblem } from "./duration.ts";
import { Runner, sleep } from "./runner.ts";

const MIN_IDLE = 60;
const MAX_TIMEOUT = 86_400;
const BACKOFF_START = 1;
const BACKOFF_MAX = 30;

export type OnArgs = { dataDir: string | undefined; events: string; match: string[]; timeout: number; idle: string | undefined; fullUrls: boolean; program: string[] | undefined };

type Watch = { events: string[]; specs: Spec[]; idle: number | undefined; fullUrls: boolean };

function watchOf(args: OnArgs): Watch {
  let events: string[];
  try {
    events = checkEvents(args.events.split(",").filter((event) => event !== ""));
  } catch (error) {
    if (error instanceof EventNameError) throw new ValueProblem(error.message);
    throw error;
  }
  if (events.length === 0) throw new ValueProblem("give at least one event");
  const waiting = events.filter(isIdleEvent);
  let idle: number | undefined;
  if (args.idle !== undefined) {
    const seconds = parseDuration(args.idle);
    if (seconds === null || seconds < MIN_IDLE) throw new ValueProblem(`--idle ${args.idle}: give a duration like 30m, at least 1m`);
    if (waiting.length === 0) throw new ValueProblem("--idle goes with tab.idle, tab.resumed, user.idle or user.active");
    idle = seconds;
  } else if (waiting.length > 0) throw new ValueProblem(`${waiting[0]} needs an idle threshold, like --idle 30m`);
  if (!(args.timeout > 0 && args.timeout <= MAX_TIMEOUT)) throw new ValueProblem("timeout must be a number of seconds, more than 0 and at most 86400");
  const specs = args.match.map((pattern) => {
    try {
      return parsePattern(pattern);
    } catch (error) {
      if (error instanceof PatternError) throw new ValueProblem(`bad match pattern ${pattern}: ${error.message}`);
      throw error;
    }
  });
  return { events, specs, idle, fullUrls: args.fullUrls };
}

function sameIdle(value: Value | undefined, idle: number | undefined): boolean {
  if (typeof value === "bigint") return value === BigInt(idle ?? -1);
  return value instanceof Float && value.value === idle;
}

function wants(watch: Watch, event: JsonObject): boolean {
  const name = event.get("event");
  if (typeof name !== "string") return false;
  if (!watch.events.includes(name) && (!watch.events.includes("*") || NAMED_ONLY_EVENTS.includes(name))) return false;
  const given = event.get("data");
  const data = given instanceof Map ? given : new Map<string, Value>();
  if (isIdleEvent(name) && !sameIdle(data.get("idle"), watch.idle)) return false;
  if (watch.specs.length === 0) return true;
  const url = data.get("url");
  if (typeof url !== "string" || url === "") return false;
  const parts = split(url);
  return watch.specs.some((spec) => matches(spec, parts));
}

function subscription(watch: Watch): JsonObject {
  const extra: JsonObject = new Map();
  if (watch.fullUrls) extra.set("fullUrls", true);
  if (watch.idle !== undefined) {
    const kind = (tab: boolean) => watch.events.some((event) => isIdleEvent(event) && TAB_IDLE_EVENTS.includes(event) === tab);
    const idle: [string, Value][] = [];
    if (kind(true)) idle.push(["tab", [BigInt(watch.idle)]]);
    if (kind(false)) idle.push(["user", [BigInt(watch.idle)]]);
    extra.set("idle", object(idle));
  }
  return extra;
}

function say(line: string): void {
  toStderr(`${inert(`radian on: ${line}`)}\n`);
}

/** Follows events until `stopped`, and connects again when Radian quits or control turns off. */
async function follow(args: OnArgs, watch: Watch, runner: Runner, stopped: AbortSignal): Promise<void> {
  const caller = cachedCaller();
  let delay = BACKOFF_START;
  let told: string | undefined;
  let connections = 0;
  while (!stopped.aborted) {
    let connection: StreamConnection | undefined;
    const close = () => connection?.close();
    stopped.addEventListener("abort", close);
    try {
      connection = await connectStream(socketFile(args.dataDir), caller, undefined, undefined, stopped);
      await connection.subscribe(watch.events, subscription(watch));
      if (told !== undefined || connections > 0) say("connected again. Events in between may have been missed.");
      connections += 1;
      delay = BACKOFF_START;
      told = undefined;
      for (;;) {
        const event = await connection.nextEvent();
        const behind = connection.takeDropped();
        const dropped = event.get("dropped");
        if (behind > 0 || (typeof dropped === "bigint" && dropped > 0n)) say(`missed ${BigInt(behind) + (typeof dropped === "bigint" ? dropped : 0n)} events before this one, because they came too fast`);
        if (wants(watch, event)) runner.offer(event);
      }
    } catch (error) {
      if (stopped.aborted) return;
      if (!(error instanceof Unreachable) && !(error instanceof MethodError)) throw error;
      const problem = error instanceof MethodError ? `Radian refused: ${strOf(error.message)}` : error.message;
      if (told !== problem) say(`${problem}; trying again`);
      told = problem;
      await Promise.race([sleep(delay), new Promise<void>((resolve) => stopped.addEventListener("abort", () => resolve(), { once: true }))]);
      delay = Math.min(delay * 2, BACKOFF_MAX);
    } finally {
      stopped.removeEventListener("abort", close);
      connection?.close();
    }
  }
}

export async function runOn(io: CommandIo, args: OnArgs): Promise<number> {
  if (!args.program || args.program.length === 0 || args.program.some((part) => part.includes("\0")) || args.program[0] === "") {
    io.err("radian on: give the program after --, like: radian on tab.opened -- ~/bin/hook");
    return 1;
  }
  let watch: Watch;
  try {
    watch = watchOf(args);
  } catch (error) {
    if (!(error instanceof ValueProblem)) throw error;
    io.err(`radian on: ${error.message}`);
    return 1;
  }
  const runner = new Runner(args.program, args.timeout, say);
  const halted = new AbortController();
  let received: string | undefined;
  for (const name of ["SIGINT", "SIGTERM", "SIGHUP"] as const) {
    process.on(name, () => {
      received ??= name;
      halted.abort();
    });
  }
  try {
    await follow(args, watch, runner, halted.signal);
  } finally {
    await runner.stop();
  }
  return received === "SIGINT" ? 130 : 0;
}
