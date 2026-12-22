import { useMemo } from "react";
import { addDays, dayLabel, hhmm, minutesOf, todayYmd, ymdOf } from "../lib/london";
import { isWorking, kindLabel, startOf, type CalEvent, type Member } from "../lib/calendar-api";

export const DAY_START = 7 * 60, DAY_END = 20 * 60, SLOT = 30, SLOT_H = 30;
export const colourOf = (i: number) => { const h = (i * 53 + 160) % 360; return { bg: `hsl(${h} 62% 92%)`, edge: `hsl(${h} 50% 38%)`, text: `hsl(${h} 45% 18%)` }; };

export interface Column { key: string; ymd: string; adviserId: string | null; title: string; sub?: string }

/** Side-by-side lanes for events that overlap in time. */
function lanes(evs: CalEvent[]) {
  const out = new Map<string, { lane: number; of: number }>();
  const sorted = [...evs].sort((a, b) => +startOf(a) - +startOf(b));
  let cluster: { id: string; lane: number; end: number }[] = []; let clusterEnd = 0;
  const flush = () => { const n = Math.max(1, ...cluster.map((c) => c.lane + 1)); cluster.forEach((c) => out.set(c.id, { lane: c.lane, of: n })); cluster = []; };
  for (const e of sorted) {
    const s = +startOf(e), end = s + e.duration_minutes * 60000;
    if (cluster.length && s >= clusterEnd) flush();
    let lane = 0; while (cluster.some((c) => c.lane === lane && c.end > s)) lane++;
    cluster.push({ id: e.id, lane, end }); clusterEnd = Math.max(clusterEnd, end);
  }
  flush();
  return out;
}

export function CalendarGrid({ columns, events, members, selected, onSlot, onEvent, onDropEvent, colours }: {
  columns: Column[]; events: CalEvent[]; members: Member[]; selected: Set<string>;
  onSlot: (c: Column, minute: number) => void; onEvent: (e: CalEvent) => void;
  onDropEvent: (id: string, c: Column, minute: number) => void; colours: Map<string, ReturnType<typeof colourOf>>;
}) {
  const slots = useMemo(() => { const a: number[] = []; for (let m = DAY_START; m < DAY_END; m += SLOT) a.push(m); return a; }, []);
  const today = todayYmd(); const nowMin = minutesOf(new Date());
  const byId = useMemo(() => new Map(members.map((m) => [m.id, m])), [members]);
  const height = slots.length * SLOT_H;

  // a slot is blocked when the adviser(s) shown there are not working
  const blocked = (c: Column, minute: number) => {
    const who = c.adviserId ? [c.adviserId] : selected.size ? [...selected] : members.map((m) => m.id);
    if (who.length === 0) return false;
    return who.every((id) => !isWorking(byId.get(id), c.ymd, minute, SLOT));
  };

  return (
    <div className="overflow-x-auto rounded-xl border border-slate-200 bg-white">
      <div className="min-w-[720px]">
        <div className="sticky top-0 z-20 grid border-b border-slate-200 bg-white" style={{ gridTemplateColumns: `56px repeat(${columns.length}, minmax(0, 1fr))` }}>
          <div />
          {columns.map((c) => (
            <div key={c.key} className={`border-l border-slate-200 px-2 py-2 text-center ${c.ymd === today ? "bg-emerald-50" : ""}`}>
              <p className="truncate text-sm font-semibold text-slate-800">{c.title}</p>
              {c.sub && <p className="text-xs text-slate-500">{c.sub}</p>}
            </div>
          ))}
        </div>
        <div className="grid" style={{ gridTemplateColumns: `56px repeat(${columns.length}, minmax(0, 1fr))` }}>
          <div className="relative" style={{ height }}>
            {slots.filter((m) => m % 60 === 0).map((m) => <span key={m} className="absolute right-2 -translate-y-2 text-xs tabular-nums text-slate-400" style={{ top: ((m - DAY_START) / SLOT) * SLOT_H }}>{hhmm(m)}</span>)}
          </div>
          {columns.map((c) => {
            const evs = events.filter((e) => ymdOf(startOf(e)) === c.ymd && (c.adviserId ? e.assigned_to === c.adviserId : selected.size === 0 || selected.has(e.assigned_to)));
            const lay = lanes(evs);
            return (
              <div key={c.key} className="relative border-l border-slate-200" style={{ height }}>
                {slots.map((m) => {
                  const past = c.ymd < today || (c.ymd === today && m + SLOT <= nowMin);
                  const off = blocked(c, m);
                  return (
                    <button key={m} type="button" aria-label={`${c.title} ${hhmm(m)}${off ? " not working" : ""}`}
                      disabled={past}
                      onClick={() => onSlot(c, m)}
                      onDragOver={(e) => { if (!past) e.preventDefault(); }}
                      onDrop={(e) => { e.preventDefault(); const id = e.dataTransfer.getData("text/plain"); if (id && !past) onDropEvent(id, c, m); }}
                      className={`block w-full border-t text-left ${m % 60 === 0 ? "border-slate-200" : "border-slate-100"} ${past ? "bg-slate-50" : off ? "cursor-pointer" : "hover:bg-emerald-50/60"}`}
                      style={{ height: SLOT_H, ...(off ? { background: "repeating-linear-gradient(135deg, #eef0f2 0 6px, #f6f7f8 6px 12px)" } : {}) }} />
                  );
                })}
                {c.ymd === today && nowMin >= DAY_START && nowMin < DAY_END && <div className="pointer-events-none absolute inset-x-0 z-10 border-t-2 border-rose-500" style={{ top: ((nowMin - DAY_START) / SLOT) * SLOT_H }} />}
                {evs.map((e) => {
                  const s = startOf(e); const top = ((minutesOf(s) - DAY_START) / SLOT) * SLOT_H; const h = Math.max(22, (e.duration_minutes / SLOT) * SLOT_H - 2);
                  if (top + h < 0 || top > height) return null;
                  const l = lay.get(e.id) ?? { lane: 0, of: 1 };
                  const col = colours.get(e.assigned_to) ?? colourOf(0);
                  const done = e.status !== "scheduled";
                  return (
                    <button key={e.id} type="button" draggable={e.status === "scheduled"} onDragStart={(ev) => { ev.dataTransfer.setData("text/plain", e.id); ev.dataTransfer.effectAllowed = "move"; }}
                      onClick={() => onEvent(e)}
                      className={`absolute z-10 overflow-hidden rounded-md border-l-4 px-1.5 py-0.5 text-left text-xs shadow-sm focus:outline-none focus-visible:ring-2 focus-visible:ring-emerald-600 ${done ? "opacity-60" : "cursor-grab"}`}
                      style={{ top: Math.max(0, top), height: h, left: `calc(${(l.lane / l.of) * 100}% + 2px)`, width: `calc(${100 / l.of}% - 4px)`, background: e.busy ? "#e5e7eb" : col.bg, borderLeftColor: col.edge, color: e.busy ? "#374151" : col.text }}>
                      <span className="block truncate font-semibold">{e.busy ? "Busy" : e.client}{e.status === "completed" ? " ✓" : e.status === "no_answer" ? " (no answer)" : e.client_response === "confirmed" ? " · confirmed" : e.client_response === "rearrange" ? " · wants to move" : e.attempts > 0 ? ` · tried ${e.attempts}x` : ""}</span>
                      {h > 34 && <span className="block truncate opacity-80">{e.busy ? (e.adviser ?? "") : `${kindLabel(e.kind)}${columnsHaveManyAdvisers(c) ? ` · ${e.adviser ?? ""}` : ""}`}</span>}
                    </button>
                  );
                })}
              </div>
            );
          })}
        </div>
      </div>
    </div>
  );
}
const columnsHaveManyAdvisers = (c: Column) => c.adviserId === null;
export { addDays, dayLabel };
