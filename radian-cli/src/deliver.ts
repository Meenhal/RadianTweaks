import { constants } from "node:os";
import { exceptionLine, inert, Output, toStderr } from "./printable.ts";

export type Said = { status: number; out: string[]; err: string[]; raw?: string; errorCode?: string | undefined };

const BROKEN_PIPE = new Set(["EPIPE", "ESHUTDOWN"].map((name) => (constants.errno as Record<string, number>)[name]));

function complaintFailed(errno: number): number {
  if (BROKEN_PIPE.has(errno)) {
    return 141;
  }
  toStderr(exceptionLine(errno));
  return 1;
}

export async function deliver(said: Said, json: boolean): Promise<number> {
  const out = new Output(json);
  let status = said.status;
  if (said.raw !== undefined) out.write(said.raw);
  for (const line of said.out) {
    out.say(line);
    if (out.closed) break;
  }
  await out.flush(() => false);
  if (out.closed) {
    status = 141;
  } else if (out.failed !== undefined) {
    return out.reportCrash();
  } else {
    for (const line of said.err) {
      const errno = out.complain(line);
      if (errno !== undefined) return complaintFailed(errno);
    }
  }
  return status;
}

export function usageFailure(message: string): number {
  const errno = toStderr(`${inert(`radian: ${message}`)}\n`);
  if (errno !== undefined) return complaintFailed(errno);
  return 2;
}
