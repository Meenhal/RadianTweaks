import { join } from "./paths.ts";

export const CONTROL_FILE = "RadianControl.json";

export function controlFilePath(root: string): string {
  return join(root, "Chromium", CONTROL_FILE);
}
