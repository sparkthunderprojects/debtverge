import { useMemo, useState } from "react";
import { Loader2, Trash2, X } from "lucide-react";
import { addTimeOff, removeTimeOff, saveHours, type Block, type Member, type TeamHours } from "../lib/calendar-api";
import { dayLabel, todayYmd } from "../lib/london";

const DAYS = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];
interface DayRow { on: boolean; a: [string, string]; b: [string, string] | null }
const toRows = (hours: Block[]): DayRow[] => DAYS.map((_, i) => {
  const bl = hours.filter((h) => h.weekday === i + 1);
  return { on: bl.length > 0, a: bl[0] ? [bl[0].start, bl[0].end] : ["09:00", "17:30"], b: bl[1] ? [bl[1].start, bl[1].end] : null };
});

export function HoursModal({ team, startUser, onClose, onSaved }: { team: TeamHours; startUser: string; onClose: () => void; onSaved: () => void }) {
  const [uid, setUid] = useState(startUser);
  const m: Member = team.members.find((x) => x.id === uid) ?? team.members[0];
  const [rows, setRows] = useState<DayRow[]>(() => toRows(m.hours));
  const [dirty, setDirty] = useState(false);
  const [busy, setBusy] = useState(false); const [err, setErr] = useState<string | null>(null); const [msg, setMsg] = useState<string | null>(null);
  const [from, setFrom] = useState(todayYmd()); const [to, setTo] = useState(todayYmd()); const [why, setWhy] = useState("");
  const canEdit = uid === team.me || team.manager;
  const pick = (id: string) => { setUid(id); setRows(toRows((team.members.find((x) => x.id === id) ?? m).hours)); setDirty(false); setMsg(null); setErr(null); };
  const set = (i: number, f: (r: DayRow) => DayRow) => { setRows((rs) => rs.map((r, j) => (j === i ? f(r) : r))); setDirty(true); };
  const blocks = useMemo<Block[]>(() => rows.flatMap((r, i) => (r.on ? [{ weekday: i + 1, start: r.a[0], end: r.a[1] }, ...(r.b ? [{ weekday: i + 1, start: r.b[0], end: r.b[1] }] : [])] : [])), [rows]);
  const run = async (f: () => Promise<void>) => { setBusy(true); setErr(null); setMsg(null); try { await f(); } catch (e) { setErr(e instanceof Error ? e.message : "That did not work"); } setBusy(false); };
  const time = "rounded-lg border border-slate-300 px-2 py-1.5 text-sm tabular-nums disabled:bg-slate-50";
  const preset = () => { setRows(DAYS.map((_, i) => ({ on: i < 5, a: ["09:00", "17:30"], b: null }))); setDirty(true); };

  return (
    <div className="fixed inset-0 z-50 flex items-start justify-center overflow-y-auto bg-slate-900/40 p-4" role="dialog" aria-modal="true" aria-label="Working hours">
      <div className="my-8 w-full max-w-2xl rounded-2xl bg-white shadow-2xl">
        <div className="flex items-center justify-between border-b border-slate-200 px-6 py-4"><h2 className="text-lg font-semibold">Working hours and time off</h2><button onClick={onClose} aria-label="Close" className="rounded p-1 hover:bg-slate-100"><X className="h-5 w-5" /></button></div>
        <div className="space-y-6 px-6 py-5">
          <div>
            <label htmlFor="who" className="mb-1 block text-xs font-medium text-slate-600">Whose hours</label>
            <select id="who" value={uid} onChange={(e) => pick(e.target.value)} className="rounded-lg border border-slate-300 px-3 py-2 text-sm">{team.members.map((x) => <option key={x.id} value={x.id}>{x.name}{x.id === team.me ? " (you)" : ""}</option>)}</select>
            {!canEdit && <p className="mt-2 text-sm text-slate-600">Only {m.name} or a manager can change these.</p>}
          </div>
          <section>
            <div className="mb-2 flex items-center justify-between"><h3 className="font-medium">Usual week (UK time)</h3>{canEdit && <button onClick={preset} className="text-sm text-emerald-700 underline">Use Monday to Friday, 9:00 to 17:30</button>}</div>
            <p className="mb-3 text-sm text-slate-600">Times outside these hours show as blocked on the calendar, and bookings outside them are refused unless someone chooses to override.</p>
            <ul className="divide-y divide-slate-100">
              {rows.map((r, i) => (
                <li key={i} className="flex flex-wrap items-center gap-x-3 gap-y-1 py-2">
                  <label className="flex w-32 items-center gap-2 text-sm"><input type="checkbox" checked={r.on} disabled={!canEdit} onChange={(e) => set(i, (x) => ({ ...x, on: e.target.checked }))} /> {DAYS[i]}</label>
                  {r.on ? (
                    <>
                      <input aria-label={`${DAYS[i]} start`} type="time" step={900} value={r.a[0]} disabled={!canEdit} onChange={(e) => set(i, (x) => ({ ...x, a: [e.target.value, x.a[1]] }))} className={time} />
                      <span className="text-slate-400">to</span>
                      <input aria-label={`${DAYS[i]} end`} type="time" step={900} value={r.a[1]} disabled={!canEdit} onChange={(e) => set(i, (x) => ({ ...x, a: [x.a[0], e.target.value] }))} className={time} />
                      {r.b ? (
                        <>
                          <span className="text-slate-400">and</span>
                          <input aria-label={`${DAYS[i]} second start`} type="time" step={900} value={r.b[0]} disabled={!canEdit} onChange={(e) => set(i, (x) => ({ ...x, b: [e.target.value, x.b![1]] }))} className={time} />
                          <span className="text-slate-400">to</span>
                          <input aria-label={`${DAYS[i]} second end`} type="time" step={900} value={r.b[1]} disabled={!canEdit} onChange={(e) => set(i, (x) => ({ ...x, b: [x.b![0], e.target.value] }))} className={time} />
                          {canEdit && <button onClick={() => set(i, (x) => ({ ...x, b: null }))} className="text-xs text-slate-500 underline">Remove</button>}
                        </>
                      ) : canEdit && <button onClick={() => set(i, (x) => ({ ...x, b: ["14:00", "17:30"], a: [x.a[0], "12:30"] }))} className="text-xs text-slate-500 underline">Add a break</button>}
                    </>
                  ) : <span className="text-sm text-slate-400">Not working</span>}
                </li>
              ))}
            </ul>
            {canEdit && <button onClick={() => void run(async () => { await saveHours(uid, blocks); setDirty(false); setMsg("Hours saved."); onSaved(); })} disabled={busy || !dirty} className="mt-3 flex items-center gap-2 rounded-lg bg-emerald-700 px-4 py-2 text-sm font-medium text-white hover:bg-emerald-800 disabled:opacity-50">{busy && <Loader2 className="h-4 w-4 animate-spin" />} Save hours</button>}
          </section>
          <section className="border-t border-slate-200 pt-5">
            <h3 className="mb-2 font-medium">Time off</h3>
            {m.time_off.length === 0 ? <p className="text-sm text-slate-500">None booked.</p> : (
              <ul className="mb-3 divide-y divide-slate-100">
                {m.time_off.map((t) => (
                  <li key={t.id} className="flex items-center justify-between py-2 text-sm"><span>{t.starts_on === t.ends_on ? dayLabel(t.starts_on) : `${dayLabel(t.starts_on)} to ${dayLabel(t.ends_on)}`}{t.reason ? <span className="text-slate-500"> · {t.reason}</span> : ""}</span>
                    {canEdit && <button aria-label="Remove time off" onClick={() => void run(async () => { await removeTimeOff(t.id); setMsg("Time off removed."); onSaved(); })} className="rounded p-1 text-slate-500 hover:bg-slate-100"><Trash2 className="h-4 w-4" /></button>}</li>
                ))}
              </ul>
            )}
            {canEdit && (
              <div className="flex flex-wrap items-end gap-3">
                <label className="text-xs text-slate-600">From<input type="date" value={from} onChange={(e) => { setFrom(e.target.value); if (to < e.target.value) setTo(e.target.value); }} className="mt-1 block rounded-lg border border-slate-300 px-2 py-1.5 text-sm" /></label>
                <label className="text-xs text-slate-600">To<input type="date" value={to} min={from} onChange={(e) => setTo(e.target.value)} className="mt-1 block rounded-lg border border-slate-300 px-2 py-1.5 text-sm" /></label>
                <label className="min-w-[140px] flex-1 text-xs text-slate-600">Reason (optional)<input value={why} onChange={(e) => setWhy(e.target.value)} placeholder="Holiday, training…" className="mt-1 block w-full rounded-lg border border-slate-300 px-2 py-1.5 text-sm" /></label>
                <button onClick={() => void run(async () => { const n = await addTimeOff(uid, from, to, why); setWhy(""); setMsg(n > 0 ? `Added. ${n} booked appointment${n === 1 ? " falls" : "s fall"} in that time: open ${n === 1 ? "it" : "them"} on the calendar and hand ${n === 1 ? "it" : "them"} to someone else.` : "Time off added."); onSaved(); })} disabled={busy} className="rounded-lg border border-slate-300 px-4 py-2 text-sm font-medium hover:bg-slate-50">Add time off</button>
              </div>
            )}
          </section>
          {err && <p role="alert" className="rounded-lg bg-rose-50 px-3 py-2 text-sm text-rose-800">{err}</p>}
          {msg && <p role="status" className="rounded-lg bg-emerald-50 px-3 py-2 text-sm text-emerald-900">{msg}</p>}
        </div>
      </div>
    </div>
  );
}
