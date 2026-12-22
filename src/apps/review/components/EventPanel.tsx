import { useState } from "react";
import { Loader2, X } from "lucide-react";
import { closeAppointment, isWorking, kindLabel, moveAppointment, NeedsConfirm, startOf, whyBusy, type CalEvent, type Member } from "../lib/calendar-api";
import { dayLabel, fromLondon, hhmm, minutesOf, timeLabel, toMin, ymdOf } from "../lib/london";

export function EventPanel({ ev, members, events, onClose, onChanged }: { ev: CalEvent; members: Member[]; events: CalEvent[]; onClose: () => void; onChanged: () => void }) {
  const s = startOf(ev);
  const [who, setWho] = useState(ev.assigned_to); const [date, setDate] = useState(ymdOf(s)); const [time, setTime] = useState(hhmm(minutesOf(s)));
  const [note, setNote] = useState(""); const [mode, setMode] = useState<null | "complete" | "cancel">(null);
  const [busy, setBusy] = useState(false); const [err, setErr] = useState<string | null>(null); const [confirm, setConfirm] = useState<string | null>(null);
  const open = ev.status === "scheduled";
  const member = members.find((m) => m.id === who);
  const hint = open && !isWorking(member, date, toMin(time), ev.duration_minutes) ? `${member?.name ?? "That adviser"} is not working then.` : null;
  const options = members.map((m) => ({ m, why: whyBusy(m, events, date, toMin(time), ev.duration_minutes, ev.id) })).sort((a, b) => Number(!!a.why) - Number(!!b.why) || a.m.name.localeCompare(b.m.name));
  const changed = who !== ev.assigned_to || date !== ymdOf(s) || time !== hhmm(minutesOf(s));

  const run = async (f: () => Promise<void>) => { setBusy(true); setErr(null); setConfirm(null); try { await f(); onChanged(); } catch (e) { if (e instanceof NeedsConfirm) setConfirm(e.message); else setErr(e instanceof Error ? e.message : "That did not work"); } setBusy(false); };
  const move = (force: boolean) => run(() => moveAppointment(ev.id, fromLondon(date, toMin(time)), who === ev.assigned_to ? null : who, force));
  const inp = "w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm outline-none focus:border-emerald-600 focus:ring-2 focus:ring-emerald-600/20";
  const lab = "mb-1 block text-xs font-medium text-slate-600";
  return (
    <aside className="fixed inset-y-0 right-0 z-40 flex w-full max-w-md flex-col border-l border-slate-200 bg-white shadow-2xl" aria-label="Appointment">
      <div className="flex items-start justify-between border-b border-slate-200 px-5 py-4">
        <div><h2 className="text-lg font-semibold">{ev.busy ? "Busy" : ev.client}</h2><p className="text-sm text-slate-600">{kindLabel(ev.kind)}{ev.case_number ? ` · ${ev.case_number}` : ""}</p></div>
        <button onClick={onClose} aria-label="Close" className="rounded p-1 hover:bg-slate-100"><X className="h-5 w-5" /></button>
      </div>
      <div className="flex-1 space-y-4 overflow-y-auto px-5 py-4 text-sm">
        <p className="text-slate-700">{dayLabel(ymdOf(s), true)}, {timeLabel(s)} for {ev.duration_minutes} minutes<br />With <b>{ev.adviser ?? "an adviser"}</b>{!open && <span className="ml-2 rounded-full bg-slate-100 px-2 py-0.5 text-xs">{ev.status === "completed" ? "Done" : "No answer"}</span>}</p>
        {ev.busy && <p className="rounded-lg bg-slate-100 px-3 py-2 text-slate-600">You can see that this adviser is busy, but not whose case it is.</p>}
        {ev.purpose && <p className="rounded-lg bg-slate-50 px-3 py-2 text-slate-700">{ev.purpose}</p>}
        {open && (
          <div className="space-y-3 border-t border-slate-200 pt-4">
            <h3 className="font-medium">Reassign or change the time</h3>
            <div><label className={lab} htmlFor="ra">Adviser</label><select id="ra" value={who} onChange={(e) => setWho(e.target.value)} className={inp}>{options.map(({ m, why }) => <option key={m.id} value={m.id}>{m.name}{m.id === ev.assigned_to ? " (current)" : ""} {why ? `— ${why}` : "— free"}</option>)}</select>
              <p className="mt-1 text-xs text-slate-500">Advisers who are free at the chosen day and time are listed first. Change the date to see who is free on another day.</p></div>
            <div className="grid grid-cols-2 gap-3"><div><label className={lab} htmlFor="rd">Date</label><input id="rd" type="date" value={date} onChange={(e) => setDate(e.target.value)} className={inp} /></div><div><label className={lab} htmlFor="rt">Time (UK)</label><input id="rt" type="time" step={300} value={time} onChange={(e) => setTime(e.target.value)} className={inp} /></div></div>
            {hint && <p className="rounded-lg bg-amber-50 px-3 py-2 text-amber-900">{hint}</p>}
            {confirm && <div role="alert" className="rounded-lg bg-amber-50 px-3 py-2 text-amber-900"><p>{confirm}.</p><button onClick={() => void move(true)} className="mt-2 rounded-lg bg-amber-600 px-3 py-1.5 font-medium text-white hover:bg-amber-700">Do it anyway</button></div>}
            <button onClick={() => void move(false)} disabled={busy || !changed} className="flex items-center gap-2 rounded-lg bg-emerald-700 px-4 py-2 font-medium text-white hover:bg-emerald-800 disabled:opacity-50">{busy && <Loader2 className="h-4 w-4 animate-spin" />} {who !== ev.assigned_to ? "Hand over" : "Move"}</button>
          </div>
        )}
        {open && !ev.busy && (
          <div className="space-y-3 border-t border-slate-200 pt-4">
            <h3 className="font-medium">After the appointment</h3>
            {mode ? (
              <>
                <label className={lab} htmlFor="nt">{mode === "complete" ? "What was discussed and agreed?" : "Why is it cancelled?"}</label>
                <textarea id="nt" value={note} onChange={(e) => setNote(e.target.value)} rows={3} className={inp} />
                <div className="flex gap-2">
                  <button onClick={() => void run(() => closeAppointment(ev.id, mode, note))} disabled={busy} className="rounded-lg bg-emerald-700 px-4 py-2 font-medium text-white hover:bg-emerald-800 disabled:opacity-50">{mode === "complete" ? "Mark as done" : "Cancel appointment"}</button>
                  <button onClick={() => { setMode(null); setNote(""); }} className="rounded-lg border border-slate-300 px-4 py-2">Back</button>
                </div>
              </>
            ) : (
              <div className="flex flex-wrap gap-2">
                <button onClick={() => setMode("complete")} className="rounded-lg border border-slate-300 px-3 py-2 hover:bg-slate-50">Mark as done</button>
                <button onClick={() => void run(() => closeAppointment(ev.id, "no_answer", ""))} className="rounded-lg border border-slate-300 px-3 py-2 hover:bg-slate-50">No answer{ev.attempts ? ` (${ev.attempts} so far)` : ""}</button>
                <button onClick={() => setMode("cancel")} className="rounded-lg border border-rose-300 px-3 py-2 text-rose-700 hover:bg-rose-50">Cancel</button>
              </div>
            )}
          </div>
        )}
        {err && <p role="alert" className="rounded-lg bg-rose-50 px-3 py-2 text-rose-800">{err}</p>}
      </div>
    </aside>
  );
}
