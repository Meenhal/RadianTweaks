import { userInfo } from "node:os";
import { dumps, type JsonObject, type Value } from "../json.ts";
import { home } from "../paths.ts";
import { exitStatus, type GroupChild, SpawnFailed, spawnGroup } from "../proc/group.ts";
import { strerror } from "../paths.ts";
import { strOf } from "../util/repr.ts";
import { formatG } from "../util/numbers.ts";

export const QUEUE_CAP = 100;
export const KILL_GRACE = 5;
export const DRAIN_GRACE = 1;
const ENV_LIMIT = 4096;
const EVENT_ENV: [string, string | null][] = [
  ["RADIAN_EVENT", null],
  ["RADIAN_WINDOW_ID", "windowId"],
  ["RADIAN_TAB_ID", "tabId"],
  ["RADIAN_PROFILE", "profile"],
  ["RADIAN_URL", "url"],
  ["RADIAN_TITLE", "title"],
];
export const EVENT_VARIABLES = EVENT_ENV.map(([name]) => name);

export function envValue(value: Value): string {
  const text = strOf(value).replace(/\0/g, "");
  const encoded = Buffer.from(text, "utf8");
  if (encoded.length <= ENV_LIMIT) return text;
  return new TextDecoder("utf-8", { fatal: false }).decode(encoded.subarray(0, ENV_LIMIT)).replace(/�$/, "");
}

export function baseEnv(): Record<string, string> {
  const env: Record<string, string> = {};
  for (const [name, value] of Object.entries(process.env)) if (value !== undefined) env[name] = value;
  return env;
}

export function dataOf(event: JsonObject): JsonObject {
  const data = event.get("data");
  return data instanceof Map ? data : new Map();
}

export function eventEnv(event: JsonObject, base: Record<string, string> = baseEnv()): Record<string, string> {
  const env = { ...base };
  const data = dataOf(event);
  const privateEvent = event.get("event") === "notification.shown";
  for (const [variable, key] of EVENT_ENV) {
    delete env[variable];
    if (privateEvent && (key === "title" || key === "url")) continue;
    const value = key === null ? event.get("event") : data.get(key);
    if (value !== undefined && value !== null && !(value instanceof Map) && !Array.isArray(value) && typeof value !== "boolean") env[variable] = envValue(value);
  }
  return env;
}

export function programArgv(program: readonly string[]): string[] {
  const [first, ...rest] = program as [string, ...string[]];
  if (!first.startsWith("~")) return [first, ...rest];
  const slash = first.indexOf("/");
  const user = slash < 0 ? first.slice(1) : first.slice(1, slash);
  const tail = slash < 0 ? "" : first.slice(slash);
  let base: string | undefined;
  if (user === "") base = home();
  else {
    try {
      if (userInfo().username === user) base = userInfo().homedir;
    } catch {
      base = undefined;
    }
  }
  if (base === undefined) return [first, ...rest];
  const trimmed = base.length > 1 ? base.replace(/\/+$/, "") : base;
  return [trimmed + tail || "/", ...rest];
}

export function wellFormedPayload(event: JsonObject): Buffer {
  return Buffer.from(`${dumps(event, "compact")}\n`, "utf8");
}

function sleep(seconds: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, Math.max(0, seconds * 1000)));
}

function within<T>(promise: Promise<T>, seconds: number): Promise<T | typeof TIMED_OUT> {
  return new Promise((resolve) => {
    const timer = setTimeout(() => resolve(TIMED_OUT), Math.max(0, seconds * 1000));
    void promise.then((value) => {
      clearTimeout(timer);
      resolve(value);
    });
  });
}

const TIMED_OUT = Symbol("timed out");

/** Runs a program for each event, one at a time. */
export class Runner {
  queue: JsonObject[] = [];
  dropped = 0;
  runs = 0;
  process: GroupChild | undefined;
  readonly task: Promise<void>;
  private closing = false;
  private lastWarning = Number.NEGATIVE_INFINITY;
  private wake: (() => void) | undefined;
  private finished = false;

  constructor(
    private readonly program: readonly string[],
    private readonly timeout: number,
    private readonly say: (line: string) => void,
    private readonly cap: number = QUEUE_CAP,
    private readonly killGrace: number = KILL_GRACE,
  ) {
    this.task = this.loop().finally(() => {
      this.finished = true;
    });
  }

  get done(): boolean {
    return this.finished;
  }

  offer(event: JsonObject): void {
    if (this.closing) return;
    if (this.queue.length >= this.cap) {
      this.queue.shift();
      this.dropped += 1;
      const now = performance.now() / 1000;
      if (now - this.lastWarning >= 5) {
        this.say(`warning: ${this.cap} events waiting, dropped the oldest (${this.dropped} so far)`);
        this.lastWarning = now;
      }
    }
    this.queue.push(event);
    this.wake?.();
  }

  private async loop(): Promise<void> {
    for (;;) {
      while (this.queue.length === 0) {
        if (this.closing) return;
        await new Promise<void>((resolve) => {
          this.wake = resolve;
        });
        this.wake = undefined;
      }
      const event = this.queue.shift() as JsonObject;
      try {
        await this.runOnce(event);
      } catch (error) {
        const name = error instanceof Error ? error.constructor.name : "Error";
        this.say(`${name}: ${error instanceof Error ? error.message : String(error)}`);
      }
    }
  }

  async runOnce(event: JsonObject): Promise<number | null> {
    this.runs += 1;
    const argv = programArgv(this.program);
    let child: GroupChild;
    try {
      child = await spawnGroup(argv, { stdin: "pipe", stdout: "inherit", stderr: "inherit", env: eventEnv(event) });
    } catch (error) {
      const reason = error instanceof SpawnFailed ? strerror(error.errno) : String(error);
      this.say(`can't run ${argv[0]}: ${reason}`);
      return null;
    }
    this.process = child;
    const exited = new Promise<number>((resolve) => {
      if (child.child.exitCode !== null || child.child.signalCode !== null) resolve(statusOf(child));
      else child.child.once("exit", () => resolve(statusOf(child)));
    });
    const deadline = performance.now() / 1000 + this.timeout;
    const left = () => Math.max(deadline - performance.now() / 1000, 0);
    let timedOut = false;
    let status: number | null = null;
    try {
      const fed = await within(this.feed(child, wellFormedPayload(event)), this.timeout);
      if (fed === TIMED_OUT) timedOut = true;
      else {
        const waited = await within(exited, left());
        if (waited === TIMED_OUT) timedOut = true;
        else status = waited;
      }
      if (timedOut) status = await this.stopGroup(child, exited);
    } finally {
      this.process = undefined;
      if (!timedOut) child.forget();
    }
    if (timedOut) this.say(`stopped after its ${formatG(this.timeout)} s timeout (with anything it left running)`);
    else if (status !== 0) this.say(`${argv[0]} exited with status ${status === null ? "None" : status}`);
    return status;
  }

  private feed(child: GroupChild, payload: Buffer): Promise<void> {
    const stdin = child.child.stdin;
    if (stdin === null) return Promise.resolve();
    return new Promise((resolve) => {
      stdin.on("error", () => resolve());
      stdin.end(payload, () => resolve());
    });
  }

  private async stopGroup(child: GroupChild, exited: Promise<number>): Promise<number | null> {
    const stopping = child.terminate(this.killGrace, DRAIN_GRACE).catch(() => {});
    const ended = await within(exited, this.killGrace);
    if (ended !== TIMED_OUT) return ended;
    await stopping;
    const last = await within(exited, DRAIN_GRACE);
    return last === TIMED_OUT ? null : last;
  }

  close(): void {
    this.closing = true;
    this.queue = [];
    this.wake?.();
  }

  async stop(grace = 2): Promise<void> {
    this.close();
    const child = this.process;
    if (child === undefined) {
      await within(this.task, grace);
      return;
    }
    await Promise.all([child.terminate(grace), within(this.task, grace)]);
  }

}

function statusOf(child: GroupChild): number {
  return exitStatus(child.child);
}

export { sleep };
