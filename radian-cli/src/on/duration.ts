import { intOfDigits, isDigits } from "../util/numbers.ts";
import { TypedError } from "../util/exceptions.ts";
import { trimSpace } from "../util/space.ts";
import { codePoints } from "../util/codepoints.ts";
import type { Value } from "../json.ts";

export class ValueProblem extends Error {}

function pyInt(text: string): bigint {
  try {
    return intOfDigits(text);
  } catch (error) {
    if (error instanceof TypedError) throw new ValueProblem(error.message);
    throw error;
  }
}

export function parseDurationExact(value: Value | undefined): bigint | null {
  if (typeof value !== "string") return null;
  const text = trimSpace(value);
  const points = codePoints(text);
  if (points.length < 2) return null;
  const unit = points[points.length - 1] as string;
  const digits = points.slice(0, -1).join("");
  if (!isDigits(digits) || !"smhd".includes(unit) || unit.length !== 1) return null;
  const size = { s: 1n, m: 60n, h: 3600n, d: 86400n }[unit as "s" | "m" | "h" | "d"];
  return pyInt(digits) * size;
}

export function parseDuration(value: Value | undefined): number | null {
  const exact = parseDurationExact(value);
  return exact === null ? null : Number(exact);
}
