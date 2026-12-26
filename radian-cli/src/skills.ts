import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import skill from "../assets/skill/SKILL.md" with { type: "text" };
import automation from "../assets/skill/references/automation.md" with { type: "text" };
import flows from "../assets/skill/references/flows.md" with { type: "text" };
import script from "../assets/skill/references/script.md" with { type: "text" };
import troubleshooting from "../assets/skill/references/troubleshooting.md" with { type: "text" };
import { COMMANDS } from "./browse/help-text.ts";
import type { Said } from "./deliver.ts";
import { home, join } from "./paths.ts";

const usages = Object.values(COMMANDS).map((help) => help.split("\n\n")[0]);
const commands = `# Every command for web pages\n\n\`radian <command> --help\` explains one.\n\n\`\`\`\n${usages.join("\n")}\n\`\`\`\n`;
const GUIDES: Readonly<Record<string, string>> = { automation, commands, flows, script, troubleshooting };
const MARKER = ".origin";
const ORIGIN = "installed by RadianTweaks\n";

export function printSkill(full: boolean): Said {
  const more = full ? Object.entries(GUIDES).map(([name, text]) => `\n--- references/${name}.md ---\n${text}`) : [];
  return { status: 0, out: [], err: [], raw: [skill, ...more].join("") };
}

export function printGuide(topic = ""): Said {
  const name = topic.trim().toLowerCase();
  const text = name === "" ? skill : GUIDES[name === "repl" ? "script" : name];
  if (text !== undefined) return { status: 0, out: [], err: [], raw: text };
  return { status: 1, out: [], err: [`radian guide: there's no guide to ${topic}. There are ${Object.keys(GUIDES).join(", ")}.`] };
}

/** Puts the skill where agents look for it, but not over one from somewhere else. */
export function install(replace: boolean): Said {
  const said: Said = { status: 0, out: [], err: [] };
  for (const agent of [".agents", ".claude"]) {
    const folder = join(home(), agent, "skills", "radian");
    if (agent !== ".agents" && !existsSync(join(home(), agent))) continue;
    const ours = existsSync(join(folder, MARKER)) && readFileSync(join(folder, MARKER), "utf8") === ORIGIN;
    if (existsSync(folder) && !ours && !replace) {
      said.status = 1;
      said.err.push(`Kept the radian skill in ${dirname(folder)}, which isn't from here. --replace puts this one there.`);
      continue;
    }
    rmSync(folder, { recursive: true, force: true });
    mkdirSync(join(folder, "references"), { recursive: true });
    writeFileSync(join(folder, "SKILL.md"), skill);
    for (const [name, text] of Object.entries(GUIDES)) writeFileSync(join(folder, "references", `${name}.md`), text);
    writeFileSync(join(folder, MARKER), ORIGIN);
    said.out.push(`Installed the radian skill in ${dirname(folder)}.`);
  }
  return said;
}
