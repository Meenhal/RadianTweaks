import { constants } from "node:os";
import type { Served } from "./argparse-cli.ts";
import { exceptionLine, inert, jsonSafe, reportCrash, stdoutFlushFailed, toStderr, writeAll, writeAsPythonBuffers } from "./printable.ts";
import { utf8 } from "./util/codepoints.ts";

const BROKEN_PIPE = new Set(["EPIPE", "ESHUTDOWN"].map((name) => (constants.errno as Record<string, number>)[name]));

function jsonRequested(argv: readonly string[]): boolean {
  const end = argv.indexOf("--");
  return (end < 0 ? argv : argv.slice(0, end)).includes("--json");
}

function complaintFailed(errno: number): number {
  if (BROKEN_PIPE.has(errno)) {
    return 141;
  }
  toStderr(exceptionLine(errno));
  return 1;
}

export function serveArgparse(served: Served, argv: string[]): number {
  if (served.stderr !== "") {
    const errno = toStderr(inert(served.stderr));
    if (errno !== undefined && served.raisedByCli) return complaintFailed(errno);
  }
  if (served.stdout === "") {
    return served.status;
  }
  const shown = utf8((jsonRequested(argv) ? jsonSafe : inert)(served.stdout));
  if (served.printedHelp) {
    const stop = writeAsPythonBuffers(shown);
    if (stop?.kind === "closed") {
      return 141;
    }
    if (stop !== undefined) {
      return reportCrash(stop.errno, stop.unwritten);
    }
    return served.status;
  }
  try {
    writeAll(1, shown);
  } catch (error) {
    const exit = stdoutFlushFailed(error);
    return exit;
  }
  return served.status;
}
