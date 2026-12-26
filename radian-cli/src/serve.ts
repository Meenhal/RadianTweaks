import { constants } from "node:os";
import { call as callControl, ControlFailure, errorCode, type Failure, interrupted } from "./control.ts";
import { OVERVIEW, OVERVIEW_ALL } from "./browse/help-text.ts";
import type { Value } from "./json.ts";
import { failed, type Kind, type Listing, methodFailed, methodOf, paramsOf, type Rendered } from "./listing.ts";
import { exceptionLine, inert, Output, reportCrash, stdoutFlushFailed, toStderr, writeAll, writeAsPythonBuffers } from "./printable.ts";
import { render } from "./render.ts";
import { utf8 } from "./util/codepoints.ts";
import { Unsupported } from "./util/exceptions.ts";

export function serveHelp(argv: string[], all = false): number {
  const shown = utf8(inert(`${all ? OVERVIEW_ALL : OVERVIEW}\n`));
  if (argv.length === 0) {
    const stop = writeAsPythonBuffers(shown);
    if (stop?.kind === "closed") {
      return 141;
    }
    if (stop !== undefined) {
      return reportCrash(stop.errno, stop.unwritten);
    }
    return 0;
  }
  try {
    writeAll(1, shown);
  } catch (error) {
    const exit = stdoutFlushFailed(error);
    return exit;
  }
  return 0;
}

type Reply = { ok: true; result: Value } | { ok: false; failure: Failure };

async function ask(kind: Kind, listing: Listing): Promise<Reply> {
  try {
    return { ok: true, result: await callControl(listing.dataDir, methodOf(kind), paramsOf(kind, listing)) };
  } catch (error) {
    if (error instanceof ControlFailure) return { ok: false, failure: error.failure };
    throw error;
  }
}

function renderReply(kind: Kind, listing: Listing, reply: Reply): Rendered {
  if (reply.ok) {
    const result = reply.result;
    if ((kind === "tabs" || kind === "groups") && (typeof result === "boolean" || typeof result === "bigint")) {
      const status = typeof result === "boolean" ? (result ? 1 : 0) : Number(BigInt.asUintN(8, result));
      return { lines: [], complaint: undefined, status, errorCode: undefined };
    }
    try {
      return render(kind, listing, result);
    } catch (error) {
      if (error instanceof Unsupported) return failed(1, "invalid_value", `radian ${kind}: Radian returned a ${kind} entry missing a required field`);
      throw error;
    }
  }
  const failure = reply.failure;
  switch (failure.kind) {
    case "unreachable":
    case "incompatible":
    case "invalid":
      return failed(2, errorCode(failure), `radian: ${failure.message}`);
    case "method":
      return methodFailed(kind, listing, failure.code, failure.message);
    case "interrupted":
      return failed(130, undefined, `radian ${kind}: interrupted`);
  }
}

export async function serveListing(kind: Kind, listing: Listing): Promise<number> {
  let reply = await ask(kind, listing);
  if (interrupted()) reply = { ok: false, failure: { kind: "interrupted" } };
  const shown = renderReply(kind, listing, reply);
  const out = new Output(listing.json);
  let status = shown.status;
  for (const line of shown.lines) {
    out.say(line);
    if (out.closed) break;
  }
  await out.flush();
  if (out.interrupted) {
    status = 130;
    const errno = out.complain(`radian ${kind}: interrupted`);
    if (errno !== undefined) return complaintFailed(errno);
  } else if (out.closed) {
    status = 141;
  } else {
    if (out.failed !== undefined) {
      return out.reportCrash();
    }
    const said = shown.crash !== undefined ? shown.crash.message : shown.complaint;
    const errno = said === undefined ? undefined : out.complain(said);
    if (errno !== undefined) return complaintFailed(errno);
  }
  return status;
}

const BROKEN_PIPE = new Set(["EPIPE", "ESHUTDOWN"].map((name) => (constants.errno as Record<string, number>)[name]));

function complaintFailed(errno: number): number {
  if (BROKEN_PIPE.has(errno)) {
    return 141;
  }
  toStderr(exceptionLine(errno));
  return 1;
}
