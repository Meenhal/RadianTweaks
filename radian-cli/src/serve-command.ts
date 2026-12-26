import type { CommandRoute } from "./commands-e.ts";
import { deliver, usageFailure } from "./deliver.ts";

export async function serveCommand(route: CommandRoute): Promise<number> {
  if (route.usage !== undefined || route.run === undefined) return usageFailure(route.usage ?? "");
  return deliver(await route.run(), route.json);
}
