export function now(): number {
  return (performance.timeOrigin + performance.now()) / 1000;
}

function floorDiv(a: number, b: number): number {
  return Math.floor(a / b);
}

function mod(a: number, b: number): number {
  return ((a % b) + b) % b;
}

export function civil(days: number): [number, number, number] {
  const z = days + 719_468;
  const era = floorDiv(z, 146_097);
  const doe = mod(z, 146_097);
  const yoe = Math.trunc((doe - Math.trunc(doe / 1460) + Math.trunc(doe / 36524) - Math.trunc(doe / 146_096)) / 365);
  const doy = doe - (365 * yoe + Math.trunc(yoe / 4) - Math.trunc(yoe / 100));
  const mp = Math.trunc((5 * doy + 2) / 153);
  const day = doy - Math.trunc((153 * mp + 2) / 5) + 1;
  const month = mp < 10 ? mp + 3 : mp - 9;
  return [yoe + era * 400 + (month <= 2 ? 1 : 0), month, day];
}

const two = (value: number) => String(value).padStart(2, "0");
const four = (value: number) => String(value).padStart(4, "0");

export function iso(seconds: number): string {
  const whole = Math.floor(seconds);
  const [year, month, day] = civil(floorDiv(whole, 86_400));
  const rest = mod(whole, 86_400);
  const millis = mod(Math.trunc(seconds * 1000), 1000);
  const clock = `${two(Math.trunc(rest / 3600))}:${two(Math.trunc((rest % 3600) / 60))}:${two(rest % 60)}`;
  return `${four(year)}-${two(month)}-${two(day)}T${clock}.${String(millis).padStart(3, "0")}Z`;
}
