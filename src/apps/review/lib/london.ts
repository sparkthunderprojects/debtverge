/** Working hours and appointments are UK wall-clock times, whatever the browser's own time zone is. */
const TZ = "Europe/London";
const fmt = new Intl.DateTimeFormat("en-GB", { timeZone: TZ, hour12: false, year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric" });

export function parts(d: Date) {
  const o: Record<string, number> = {};
  for (const p of fmt.formatToParts(d)) if (p.type !== "literal") o[p.type] = Number(p.value);
  return { y: o.year, m: o.month, d: o.day, hh: o.hour === 24 ? 0 : o.hour, mm: o.minute };
}
const pad = (n: number) => String(n).padStart(2, "0");
export const ymdOf = (d: Date) => { const p = parts(d); return `${p.y}-${pad(p.m)}-${pad(p.d)}`; };
export const minutesOf = (d: Date) => { const p = parts(d); return p.hh * 60 + p.mm; };
export const todayYmd = () => ymdOf(new Date());

export function addDays(ymd: string, n: number): string {
  const [y, m, d] = ymd.split("-").map(Number);
  const t = new Date(Date.UTC(y, m - 1, d + n));
  return `${t.getUTCFullYear()}-${pad(t.getUTCMonth() + 1)}-${pad(t.getUTCDate())}`;
}
/** 1 = Monday … 7 = Sunday */
export function isoDow(ymd: string): number { const [y, m, d] = ymd.split("-").map(Number); const w = new Date(Date.UTC(y, m - 1, d)).getUTCDay(); return w === 0 ? 7 : w; }
export const mondayOf = (ymd: string) => addDays(ymd, 1 - isoDow(ymd));

function offsetMs(ts: number): number {
  const t = Math.floor(ts / 60000) * 60000;
  const p = parts(new Date(t));
  return Date.UTC(p.y, p.m - 1, p.d, p.hh, p.mm) - t;
}
/** The moment that is `minutes` after midnight on `ymd` in the UK. */
export function fromLondon(ymd: string, minutes: number): Date {
  const [y, m, d] = ymd.split("-").map(Number);
  const guess = Date.UTC(y, m - 1, d, 0, minutes);
  let t = guess - offsetMs(guess);
  t = guess - offsetMs(t);
  return new Date(t);
}
export const hhmm = (min: number) => `${pad(Math.floor(min / 60))}:${pad(min % 60)}`;
export const toMin = (s: string) => { const [h, m] = s.split(":").map(Number); return h * 60 + (m || 0); };
export const dayLabel = (ymd: string, long = false) => new Date(ymd + "T12:00:00Z").toLocaleDateString("en-GB", { weekday: long ? "long" : "short", day: "numeric", month: long ? "long" : "short", timeZone: "UTC" });
export const timeLabel = (d: Date) => d.toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit", timeZone: TZ });
