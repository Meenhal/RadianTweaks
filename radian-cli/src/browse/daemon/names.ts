import { MUTATING as MUTATING_COMMANDS } from "../tables.ts";

export const MUTATING: ReadonlySet<string> = new Set(MUTATING_COMMANDS);

export const SKIPPED: Readonly<Record<string, string>> = {
  connect: "radian always drives the running Radian (pick the endpoint with --data-dir, --port or --ws)",
  inspect: "opening DevTools on the user's tab isn't something the radian command does",
  install: "Radian is the browser; there's nothing to install",
  upgrade: "Radian updates the radian command itself",
  doctor: "run `radian session info` instead",
  dashboard: "not part of radian",
  chat: "radian doesn't talk to an AI",
  mcp: "not part of radian",
  profiles: "radian never reads browser profiles",
  confirm: "action confirmation (--confirm-actions) isn't part of radian",
  deny: "action confirmation (--confirm-actions) isn't part of radian",
  swipe: "iOS isn't supported",
  tap: "iOS isn't supported",
  device: "iOS isn't supported",
  skills: "use `radian --skill` (or `radian skills get --full`) to print the skill, `radian skills install` to copy it",
};
