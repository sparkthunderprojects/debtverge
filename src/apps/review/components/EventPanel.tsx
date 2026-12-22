import { useEffect, useState } from "react";
import { Loader2, X } from "lucide-react";
import { closeAppointment, isWorking, kindLabel, moveAppointment, NeedsConfirm, noAnswer, recordOutcome, reviewForEvent, startOf, whyBusy, type CalEvent, type Member, type ReviewInfo } from "../lib/calendar-api";
import { addDays, dayLabel, fromLondon, hhmm, isoDow, minutesOf, timeLabel, toMin, ymdOf } from "../lib/london";

const nextWorkingDay = (ymd: string) => { let d = addDays(ymd, 1); while (isoDow(d) > 5) d = addDays(d, 1); return d; };
const OUTCOME_LABEL: Record<string, string> = { no_change: "Payment unchanged", increase_agreed: "Client agreed to a higher payment", increase_declined: "Client declined a higher payment", circumstances_changed: "Circumstances have changed", other: "Done" };

/** What can happen on a review call depends on what the review found. `rv` is undefined while loading, null when there is no open review. */
function outcomeOptions(rv: ReviewInfo | null | undefined): [string, string][] {
  if (!rv || ["completed", "cancelled"].includes(rv.status)) return [];
  const changed: [string, string] = ["circumstances_changed", "Their circumstances have changed: redo the review sooner"];
  if (rv.increase_proposed) return [["increase_agreed", `Client agreed to £${(rv.proposed_payment ?? 0).toFixed(2)} a month`], ["increase_declined", "Client declined the higher payment"], changed, ["other", "No decision yet: the review stays open"]];
  if (rv.proposed_payment != null && rv.status !== "due") return [["no_change", "Payment stays the same: complete the review"], changed, ["other", "Review stays open"]];
  return [["no_change", "Call held: the review findings still need recording"], changed, ["other", "Review stays open"]];
}

export function EventPanel({ ev, members, events, onClose, onChanged, onRefresh }: { ev: CalEvent; members: Member[]; events: CalEvent[]; onClose: () => void; onChanged: (message?: string) => void; onRefresh: () => void }) {
  const s = startOf(ev);
  const [who, setWho] = useState(ev.assigned_to); const [date, setDate] = useState(ymdOf(s)); const [time, setTime] = useState(hhmm(minutesOf(s)));
  const [note, setNote] = useState(""); const [mode, setMode] = useState<null | "complete" | "cancel">(null);
  const [outcome, setOutcome] = useState(""); const [mins, setMins] = useState(""); const [follow, setFollow] = useState("");
  const [rv, setRv] = useState<ReviewInfo | null | undefined>(ev.review_id ? undefined : null);
  const [rebook, setRebook] = useState<null | { attempts: number }>(null); const [rd, setRd] = useState(nextWorkingDay(ymdOf(s))); const [rt, setRt] = useState(hhmm(minutesOf(s)));
  const [busy, setBusy] = useState(false); const [err, setErr] = useState<string | null>(null); const [confirm, setConfirm] = useState<string | null>(null); const [retry, setRetry] = useState<null | (() => void)>(null);
  const open = ev.status === "scheduled";
  const member = members.find((m) => m.id === who);
  const hint = open && !isWorking(member, date, toMin(time), ev.duration_minutes) ? `${member?.name ?? "That adviser"} is not working then.` : null;
  const options = members.map((m) => ({ m, why: whyBusy(m, events, date, toMin(time), ev.duration_minutes, ev.id) })).sort((a, b) => Number(!!a.why) - Number(!!b.why) || a.m.name.localeCompare(b.m.name));
  const changed = who !== ev.assigned_to || date !== ymdOf(s) || time !== hhmm(minutesOf(s));
  const choices = outcomeOptions(rv);

  useEffect(() => {
    if (mode !== "complete" || !ev.review_id || !ev.case_id) return;
    let live = true;
    void reviewForEvent(ev.case_id, ev.review_id).then((r) => { if (live) { setRv(r); const o = outcomeOptions(r); setOutcome(o[0]?.[0] ?? ""); } }).catch(() => { if (live) setRv(null); });
    return () => { live = false; };
  }, [mode, ev.review_id, ev.case_id]);

  /** Runs one action. The action returns a message to finish with, "stay" to keep the panel open, or nothing. */
  const run = async (f: () => Promise<string | void>, again?: () => void) => {
    setBusy(true); setErr(null); setConfirm(null); setRetry(null);
    try { const r = await f(); if (r !== "stay") onChanged(typeof r === "string" ? r : undefined); }
    catch (e) { if (e instanceof NeedsConfirm) { setConfirm(e.message); if (again) setRetry(() => again); } else setErr(e instanceof Error ? e.message : "That did not work"); }
    setBusy(false);
  };
  const move = (d: string, t: string, to: string | null, force: boolean, done: string): Promise<void> =>
    run(async () => { await moveAppointment(ev.id, fromLondon(d, toMin(t)), to, force); return done; }, () => void move(d, t, to, true, done));
  const saveOutcome = () => run(async () => {
    const r = await recordOutcome(ev.id, ev.review_id && choices.length ? outcome : "other", note, mins ? Number(mins) : null, follow ? Number(follow) : null);
    return (r.review === "completed" ? "Done. The review is complete and the follow-up tasks have been raised." : r.review === "open" ? "Done. The review is still open: its next steps are in the case tasks." : "Done.") + (r.follow_up ? " A follow-up call is on the task list." : "");
  });
  const tryNoAnswer = () => run(async () => {
    const r = await noAnswer(ev.id, "");
    if (r.closed) return "Three calls went unanswered. A task has been raised to write to the client and try another way to reach them.";
    setRebook({ attempts: r.attempts }); onRefresh(); return "stay";
  });
  const inp = "w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm outline-none focus:border-emerald-600 focus:ring-2 focus:ring-emerald-600/20";
  const lab = "mb-1 block text-xs font-medium text-slate-600";
  const needsOutcome = mode === "complete" && !!ev.review_id && rv === undefined;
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
        {open && !ev.busy && ev.client_response === "confirmed" && <p className="rounded-lg bg-emerald-50 px-3 py-2 text-emerald-900">The client has confirmed this appointment.</p>}
        {open && !ev.busy && ev.client_response === "rearrange" && <p className="rounded-lg bg-amber-50 px-3 py-2 text-amber-900">The client asked to change this appointment{ev.client_note ? `: “${ev.client_note}”` : ""}. Move it below once you have agreed a new time with them.</p>}
        {open && !ev.busy && !ev.client_response && ev.reminder_queued_at && <p className="text-xs text-slate-500">A reminder for the client has been queued.</p>}
        {!open && !ev.busy && ev.outcome && <p className="rounded-lg bg-slate-50 px-3 py-2 text-slate-700"><b>{OUTCOME_LABEL[ev.outcome] ?? ev.outcome}</b>{ev.outcome_note ? <><br />{ev.outcome_note}</> : null}</p>}

        {open && rebook && (
          <div className="space-y-3 rounded-lg bg-amber-50 px-3 py-3 text-amber-900">
            <p><b>No answer: attempt {rebook.attempts} of 3.</b> Choose a time to try again.</p>
            <div className="grid grid-cols-2 gap-3"><div><label className={lab} htmlFor="bd">Date</label><input id="bd" type="date" value={rd} onChange={(e) => setRd(e.target.value)} className={inp} /></div><div><label className={lab} htmlFor="bt">Time (UK)</label><input id="bt" type="time" step={300} value={rt} onChange={(e) => setRt(e.target.value)} className={inp} /></div></div>
            <div className="flex gap-2"><button onClick={() => void move(rd, rt, null, false, "Rebooked.")} disabled={busy} className="rounded-lg bg-amber-600 px-4 py-2 font-medium text-white hover:bg-amber-700 disabled:opacity-50">Rebook</button><button onClick={() => setRebook(null)} className="rounded-lg border border-amber-400 px-4 py-2">Leave it</button></div>
          </div>
        )}

        {open && (
          <div className="space-y-3 border-t border-slate-200 pt-4">
            <h3 className="font-medium">Reassign or change the time</h3>
            <div><label className={lab} htmlFor="ra">Adviser</label><select id="ra" value={who} onChange={(e) => setWho(e.target.value)} className={inp}>{options.map(({ m, why }) => <option key={m.id} value={m.id}>{m.name}{m.id === ev.assigned_to ? " (current)" : ""} {why ? `— ${why}` : "— free"}</option>)}</select>
              <p className="mt-1 text-xs text-slate-500">Advisers who are free at the chosen day and time are listed first. Change the date to see who is free on another day.</p></div>
            <div className="grid grid-cols-2 gap-3"><div><label className={lab} htmlFor="rdate">Date</label><input id="rdate" type="date" value={date} onChange={(e) => setDate(e.target.value)} className={inp} /></div><div><label className={lab} htmlFor="rtime">Time (UK)</label><input id="rtime" type="time" step={300} value={time} onChange={(e) => setTime(e.target.value)} className={inp} /></div></div>
            {hint && <p className="rounded-lg bg-amber-50 px-3 py-2 text-amber-900">{hint}</p>}
            <button onClick={() => void move(date, time, who === ev.assigned_to ? null : who, false, who !== ev.assigned_to ? "Handed over." : "Moved.")} disabled={busy || !changed} className="flex items-center gap-2 rounded-lg bg-emerald-700 px-4 py-2 font-medium text-white hover:bg-emerald-800 disabled:opacity-50">{busy && <Loader2 className="h-4 w-4 animate-spin" />} {who !== ev.assigned_to ? "Hand over" : "Move"}</button>
          </div>
        )}
        {confirm && <div role="alert" className="rounded-lg bg-amber-50 px-3 py-2 text-amber-900"><p>{confirm}.</p>{retry && <button onClick={retry} className="mt-2 rounded-lg bg-amber-600 px-3 py-1.5 font-medium text-white hover:bg-amber-700">Do it anyway</button>}</div>}

        {open && !ev.busy && (
          <div className="space-y-3 border-t border-slate-200 pt-4">
            <h3 className="font-medium">After the appointment</h3>
            {mode === "complete" ? (
              <>
                {needsOutcome ? <p className="flex items-center gap-2 text-slate-600"><Loader2 className="h-4 w-4 animate-spin" /> Checking the review...</p> : (
                  <>
                    {choices.length > 0 && (
                      <fieldset className="space-y-1.5"><legend className={lab}>How did the call go?</legend>
                        {choices.map(([v, l]) => <label key={v} className="flex items-start gap-2 rounded-lg border border-slate-200 px-3 py-2 hover:bg-slate-50"><input type="radio" name="oc" value={v} checked={outcome === v} onChange={() => setOutcome(v)} className="mt-0.5" /><span>{l}</span></label>)}
                      </fieldset>
                    )}
                    <div><label className={lab} htmlFor="nt">What was discussed and agreed?</label><textarea id="nt" value={note} onChange={(e) => setNote(e.target.value)} rows={3} className={inp} /><p className="mt-1 text-xs text-slate-500">This is saved on the client's file as a call note.</p></div>
                    <div className="grid grid-cols-2 gap-3">
                      <div><label className={lab} htmlFor="mn">Call length (minutes)</label><input id="mn" type="number" min={1} max={480} value={mins} onChange={(e) => setMins(e.target.value)} className={inp} placeholder="Optional" /></div>
                      <div><label className={lab} htmlFor="fu">Follow up</label><select id="fu" value={follow} onChange={(e) => setFollow(e.target.value)} className={inp}><option value="">No follow-up</option><option value="1">Tomorrow</option><option value="3">In 3 days</option><option value="7">In a week</option><option value="14">In 2 weeks</option><option value="30">In a month</option></select></div>
                    </div>
                  </>
                )}
                <div className="flex gap-2">
                  <button onClick={() => void saveOutcome()} disabled={busy || needsOutcome || (choices.length > 0 && !outcome)} className="flex items-center gap-2 rounded-lg bg-emerald-700 px-4 py-2 font-medium text-white hover:bg-emerald-800 disabled:opacity-50">{busy && <Loader2 className="h-4 w-4 animate-spin" />} Save and finish</button>
                  <button onClick={() => { setMode(null); setNote(""); }} className="rounded-lg border border-slate-300 px-4 py-2">Back</button>
                </div>
              </>
            ) : mode === "cancel" ? (
              <>
                <label className={lab} htmlFor="ct">Why is it cancelled?</label>
                <textarea id="ct" value={note} onChange={(e) => setNote(e.target.value)} rows={3} className={inp} />
                <div className="flex gap-2">
                  <button onClick={() => void run(async () => { await closeAppointment(ev.id, "cancel", note); return "Cancelled."; })} disabled={busy} className="rounded-lg bg-rose-700 px-4 py-2 font-medium text-white hover:bg-rose-800 disabled:opacity-50">Cancel appointment</button>
                  <button onClick={() => { setMode(null); setNote(""); }} className="rounded-lg border border-slate-300 px-4 py-2">Back</button>
                </div>
              </>
            ) : (
              <div className="flex flex-wrap gap-2">
                <button onClick={() => setMode("complete")} className="rounded-lg bg-emerald-700 px-3 py-2 font-medium text-white hover:bg-emerald-800">Mark as done</button>
                <button onClick={() => void tryNoAnswer()} disabled={busy} className="rounded-lg border border-slate-300 px-3 py-2 hover:bg-slate-50 disabled:opacity-50">No answer{(rebook?.attempts ?? ev.attempts) ? ` (${rebook?.attempts ?? ev.attempts} so far)` : ""}</button>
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
