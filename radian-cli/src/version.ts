declare const RADIAN_CLI_VERSION: string | undefined;
declare const RADIAN_CLI_BUILD: string | undefined;

export function cliVersion(): string {
  return typeof RADIAN_CLI_VERSION === "string" ? RADIAN_CLI_VERSION : "0.0.0.dev0";
}

export const BUILD_OVERRIDE = "RADIAN_BROWSE_BUILD";

export function buildStamp(): string {
  const override = process.env[BUILD_OVERRIDE];
  if (override) return override;
  return typeof RADIAN_CLI_BUILD === "string" ? RADIAN_CLI_BUILD : `${cliVersion()}+source`;
}
