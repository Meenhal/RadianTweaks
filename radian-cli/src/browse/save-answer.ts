import { type JsonObject, type Value } from "../json.ts";
import type { Secrets } from "../redact.ts";
import { exitOf, textOf } from "./answer.ts";
import { PythonCrash } from "./errors.ts";
import { AS_TEXT, BodyDamaged, content, isJsonText, save, savedBody, savedBodyLine, savedLine, savedSummary, writeFailure } from "./outfile.ts";
import type { Printer } from "./output.ts";
import { loadJson } from "../util/json-decode.ts";
import { trimSpace } from "../util/space.ts";

type Outcome = { status: number | bigint; crash?: PythonCrash | undefined };

function stream(answer: JsonObject, key: string, secrets: Secrets): string | PythonCrash {
  const text = textOf(answer.get(key), secrets.known());
  if (text instanceof PythonCrash) return text;
  return text === "" ? "" : secrets.redact(text);
}

export function textForFile(path: string, out: string): string {
  if (!path.toLowerCase().endsWith(".json")) return out;
  const body = out.endsWith("\n") ? out.slice(0, -1) : out;
  return isJsonText(body) ? out : `${JSON.stringify(body)}\n`;
}

function saveTo(path: string, text: string, printer: Printer): string | null {
  try {
    return save(path, text);
  } catch (error) {
    printer.err(`✗ Couldn't write ${path}: ${writeFailure(error)}. The command ran; its output follows.\n`);
    printer.out(text);
    return null;
  }
}

function saveBody(path: string, body: Uint8Array, out: string, printer: Printer, exit: number | bigint): Outcome {
  let target: string;
  try {
    target = save(path, body);
  } catch (error) {
    printer.err(`✗ Couldn't write ${path}: ${writeFailure(error)}\n`);
    return { status: 1 };
  }
  let data: JsonObject = new Map();
  try {
    const payload = loadJson(out);
    const given = payload instanceof Map ? payload.get("data") : undefined;
    if (given instanceof Map) data = given;
  } catch {}
  printer.out(savedBodyLine(target, body, data));
  return { status: exit };
}

export function saveAnswer(answer: JsonObject, secrets: Secrets, printer: Printer, command: string, path: string): Outcome {
  const out = stream(answer, "out", secrets);
  if (out instanceof PythonCrash) return { status: 1, crash: out };
  const err = stream(answer, "err", secrets);
  if (err instanceof PythonCrash) return { status: 1, crash: err };
  const exit = exitOf(answer.get("exit"));
  if (exit instanceof PythonCrash) return { status: 1, crash: exit };
  printer.err(err);
  if (AS_TEXT.includes(command)) {
    if (exit) {
      printer.out(out);
      return { status: exit };
    }
    const target = saveTo(path, textForFile(path, out), printer);
    if (target === null) return { status: 1 };
    printer.out(savedLine(target, out));
    return { status: exit };
  }
  let body: Uint8Array | null;
  try {
    body = savedBody(command, answer);
  } catch (error) {
    if (!(error instanceof BodyDamaged)) throw error;
    printer.err(`✗ The response body didn't arrive whole, so ${path} wasn't written; run the command again\n`);
    return { status: 1 };
  }
  if (body !== null) return saveBody(path, body, out, printer, exit);
  let payload: Value;
  try {
    payload = loadJson(out);
  } catch {
    printer.out(out);
    return { status: exit };
  }
  if (!(payload instanceof Map) || payload.get("success") !== true) {
    const message = payload instanceof Map ? payload.get("error") : null;
    printer.err(`✗ ${typeof message === "string" && message ? message : "the command failed"}\n`);
    return { status: exit || 1 };
  }
  const given = payload.get("data");
  const data: JsonObject = given instanceof Map ? given : new Map();
  const [text, summary] = content(command, data, path);
  if (!trimSpace(text)) {
    printer.err(`✗ ${command} returned nothing to save, so ${path} wasn't written\n`);
    return { status: 1 };
  }
  const target = saveTo(path, text, printer);
  if (target === null) return { status: 1 };
  printer.out(savedSummary(target, text, summary, data.get("logs")));
  return { status: exit };
}
