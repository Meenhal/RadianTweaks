import { codePoints } from "./codepoints.ts";
import { CliError } from "./exceptions.ts";
import { SPACE_CLASS } from "./space.ts";
import { decimalValue } from "./unicode.ts";

export class PatternError extends CliError {
  constructor(message: string) {
    super(message, 1, "invalid_value");
  }
}

const UNICODE_WORD_SET = "\\p{L}\\p{N}_";
const UNICODE_WORD = `[${UNICODE_WORD_SET}]`;
const BOUNDARY = `(?:(?<=${UNICODE_WORD})(?!${UNICODE_WORD})|(?<!${UNICODE_WORD})(?=${UNICODE_WORD}))`;
const REGEX_SYNTAX = new Set([..."^$\\.*+?()[]{}|/"]);
const CLASS_REGEX_SYNTAX = new Set([..."^$\\.*+?()[]{}|/-"]);

function escapeOutside(ch: string, inClass: boolean): string | undefined {
  switch (ch) {
    case "d":
      return "\\p{Nd}";
    case "D":
      return inClass ? undefined : "\\P{Nd}";
    case "s":
      return inClass ? SPACE_CLASS : `[${SPACE_CLASS}]`;
    case "S":
      return inClass ? undefined : `[^${SPACE_CLASS}]`;
    case "w":
      return inClass ? UNICODE_WORD_SET : UNICODE_WORD;
    case "W":
      return inClass ? undefined : `[^${UNICODE_WORD_SET}]`;
    case "b":
      return inClass ? "\\x08" : BOUNDARY;
    case "Z":
      return inClass ? undefined : "$";
    default:
      return undefined;
  }
}

export function unicodeRegex(pattern: string, flags = ""): RegExp {
  let source = pattern;
  let extra = "";
  const inline = /^\(\?([a-z]+)\)/.exec(source);
  if (inline !== null) {
    if (inline[1]?.includes("i")) extra += "i";
    source = source.slice(inline[0].length);
  }
  let out = "";
  let inClass = false;
  for (let at = 0; at < source.length; at += 1) {
    const ch = source[at] as string;
    if (ch === "\\") {
      const next = source[at + 1] ?? "";
      at += 1;
      if (inClass && next === "S" && out.endsWith(SPACE_CLASS)) {
        out = `${out.slice(0, -SPACE_CLASS.length)}\\s\\S`;
        continue;
      }
      const mapped = escapeOutside(next, inClass);
      if (mapped !== undefined) out += mapped;
      else if (/[A-Za-z0-9]/.test(next)) {
        if (["D", "S", "W", "Z"].includes(next)) throw new Error(`unicodeRegex: \\${next} inside a class isn't supported`);
        out += `\\${next}`;
      } else if ((inClass ? CLASS_REGEX_SYNTAX : REGEX_SYNTAX).has(next)) out += `\\${next}`;
      else out += next;
      continue;
    }
    if (ch === "[" && !inClass) {
      inClass = true;
      out += ch;
      if (source[at + 1] === "^") {
        out += "^";
        at += 1;
      }
      if (source[at + 1] === "]") {
        out += "\\]";
        at += 1;
      }
      continue;
    }
    if (ch === "]" && inClass) inClass = false;
    else if (inClass && (ch === "[" || ch === "/" || ch === "{" || ch === "}" || ch === "(" || ch === ")" || ch === "|")) {
      out += `\\${ch}`;
      continue;
    }
    out += ch;
  }
  return new RegExp(out, `u${extra}${flags}`);
}

type DigitMatch = { groups: (string | undefined)[]; digits: (string | undefined)[] };

export class DigitPattern {
  private readonly pattern: RegExp;

  constructor(source: string, flags = "") {
    this.pattern = new RegExp(`^(?:${source.replaceAll("\\s", `[${SPACE_CLASS}]`)})$`, `${flags}d`);
  }

  fullmatch(text: string): DigitMatch | undefined {
    const points = codePoints(text);
    let mapped = "";
    let digits = "";
    for (const point of points) {
      const code = point.codePointAt(0) as number;
      const value = code < 0x80 ? -1 : decimalValue(code);
      if (value >= 0) {
        mapped += String.fromCharCode(0x30 + value);
        digits += String.fromCharCode(0x30 + value);
      } else {
        const unit = point.length === 1 ? point : "\ue000";
        mapped += unit;
        digits += unit;
      }
    }
    const match = this.pattern.exec(mapped);
    if (match === null || match.indices === undefined) return undefined;
    const groups: (string | undefined)[] = [];
    const ascii: (string | undefined)[] = [];
    for (let index = 1; index < match.length; index += 1) {
      const span = match.indices[index];
      groups.push(span === undefined ? undefined : points.slice(span[0], span[1]).join(""));
      ascii.push(span === undefined ? undefined : digits.slice(span[0], span[1]));
    }
    return { groups, digits: ascii };
  }
}
