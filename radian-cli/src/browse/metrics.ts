import { AsyncLocalStorage } from "node:async_hooks";
import { safeCode } from "./codes.ts";
import { isOldMillis } from "./limits.ts";

// What one request notes on its way to its answer: the code it failed with, the images it shows, and times given without a unit.

export const FAILED_WITHOUT_CODE = "command_failed";

export function clock(): number {
  return performance.now() / 1000;
}

export type DisplayImage = {
  path: string;
  scale: number | null;
  dpr: number | null;
  viewport: { width: number; height: number } | null;
  image: { width: number; height: number } | null;
  region: { x: number; y: number; width: number; height: number } | null;
  dev?: string;
  ino?: string;
  size?: number;
  data?: string;
  mimeType?: string;
};

export class Metrics {
  errorCode: string | null = null;
  failedStepCodeKept = false;
  display: DisplayImage[] | null = null;
  readonly bareTimes = new Set<number>();
}

const current = new AsyncLocalStorage<Metrics>();

export function begin<T>(run: (metrics: Metrics) => T): T {
  const metrics = new Metrics();
  return current.run(metrics, () => run(metrics));
}

export function active(): Metrics | undefined {
  return current.getStore();
}

export function noteBareTime(number: number): void {
  current.getStore()?.bareTimes.add(number);
}

export function bareTimeNote(numbers: ReadonlySet<number>): string {
  if (numbers.size === 0) return "";
  const read = [...numbers].map((number) => (isOldMillis(number) ? `${number}ms` : `${number}s`));
  const write = [...numbers].map((number) => (!isOldMillis(number) ? `${number}s or ${number}ms` : number % 1000 === 0 ? `${number / 1000}s` : `${number}ms`));
  return `read as ${read.join(", ")}; write ${write.join(", ")}\n`;
}

/** A batch or a script fails with the code of its first failed step. */
export function failedStep(code: string | null | undefined, provisional = false): void {
  const metrics = current.getStore();
  if (!metrics) return;
  metrics.errorCode = safeCode(code) ?? FAILED_WITHOUT_CODE;
  metrics.failedStepCodeKept = !provisional;
}

export type RenderedResult = { failed?: unknown } | null | undefined;
export type RenderedError = { code?: string | null; exit?: number | null };

export function rendered(result: RenderedResult, error: RenderedError | null | undefined): void {
  const metrics = current.getStore();
  if (!metrics || metrics.failedStepCodeKept) return;
  if (error) metrics.errorCode = error.code || (error.exit === 1 ? FAILED_WITHOUT_CODE : null);
  else if (metrics.errorCode === null && result?.failed) metrics.errorCode = FAILED_WITHOUT_CODE;
}
