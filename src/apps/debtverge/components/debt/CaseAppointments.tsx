import { useState } from "react";
import { CalendarClock, ClipboardCheck, Phone, Plus } from "lucide-react";
import { useAuth } from "@/core/auth";
import { memberLabel, useTeam } from "@/apps/debtverge/lib/team-hooks";
import {
  APPT_KINDS, REVIEW_STATUS, apptKindLabel, completeReview, createAppointment, recordReview, startReview, updateAppointment, useCaseAppointments, useCaseReviews, type Appointment, type Review,
} from "@/apps/debtverge/lib/appointment-hooks";
import type { DebtCase } from "@/core/types";

const fmtWhen = (iso: string) => new Date(iso).toLocaleString("en-GB", { weekday: "short", day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
const fmtDay = (s: string | null) => (s ? new Date(s.slice(0, 10) + "T00:00:00").toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }) : "—");
const gbp = (n: number | null) => (n === null ? "—" : `£${Number(n).toFixed(2)}`);
const localInput = (d: Date) => new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 16);
const lbl = "mb-1 block text-xs font-semibold text-slate-500 dark:text-slate-400";

/** Booking form. Used for any call or visit, and for the call a review needs. */
function BookForm({ caseId, defaultAdviser, review, onDone, onCancel }: { caseId: string; defaultAdviser: string | null; review?: Review | null; onDone: () => void; onCancel: () => void }) {
  const { members } = useTeam();
  const tomorrow = new Date(Date.now() + 86400000); tomorrow.setHours(10, 0, 0, 0);
  const [kind, setKind] = useState(review ? "annual_review_call" : "general_call");
  const [when, setWhen] = useState(localInput(tomorrow));
  const [mins, setMins] = useState(30);
  const [who, setWho] = useState(defaultAdviser ?? "");
  const [purpose, setPurpose] = useState(review ? `Discuss the annual review: a payment of ${gbp(review.proposed_payment)} a month is proposed` : "");
  const [err, setErr] = useState<string | null>(null);
  const [clash, setClash] = useState(false);
  const [busy, setBusy] = useState(false);
  const submit = async (force: boolean) => {
    setBusy(true); setErr(null);
    try {
      await createAppointment({ caseId, kind, startsAt: new Date(when).toISOString(), minutes: mins, assignedTo: who || null, purpose, reviewId: review?.id ?? null, force });
      onDone();
    } catch (e) {
      const m = e instanceof Error ? e.message : "Could not book";
      if (m.startsWith("CLASH")) { setClash(true); setErr("That adviser already has an appointment then."); } else setErr(m);
    } finally { setBusy(false); }
  };
  return (
    <form onSubmit={(e) => { e.preventDefault(); submit(false); }} className="grid grid-cols-2 gap-3 rounded-xl border border-slate-200 p-3 dark:border-slate-700">
      <label><span className={lbl}>Type</span><select value={kind} onChange={(e) => setKind(e.target.value)} className="input text-sm">{APPT_KINDS.map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
      <label><span className={lbl}>Who takes it</span><select value={who} onChange={(e) => setWho(e.target.value)} className="input text-sm"><option value="">Me</option>{members.map((m) => <option key={m.user_id} value={m.user_id}>{memberLabel(m)}</option>)}</select></label>
      <label><span className={lbl}>Date and time</span><input type="datetime-local" value={when} onChange={(e) => { setWhen(e.target.value); setClash(false); }} className="input text-sm" required /></label>
      <label><span className={lbl}>Length (minutes)</span><input type="number" min={5} max={480} step={5} value={mins} onChange={(e) => setMins(Number(e.target.value))} className="input text-sm" /></label>
      <label className="col-span-2"><span className={lbl}>What it is for</span><input value={purpose} onChange={(e) => setPurpose(e.target.value)} className="input text-sm" required minLength={3} /></label>
      {err && <p className="col-span-2 text-sm text-rose-600" role="alert">{err}</p>}
      <div className="col-span-2 flex flex-wrap gap-2">
        <button type="submit" disabled={busy} className="btn btn-primary bg-emerald-600 text-sm hover:bg-emerald-700 disabled:opacity-40">Book it</button>
        {clash && <button type="button" onClick={() => submit(true)} disabled={busy} className="btn btn-secondary text-sm">Book it anyway</button>}
        <button type="button" onClick={onCancel} className="btn btn-secondary text-sm">Cancel</button>
      </div>
    </form>
  );
}

function ApptRow({ a, onChange }: { a: Appointment; onChange: () => void }) {
  const [mode, setMode] = useState<null | "complete" | "cancel" | "reschedule">(null);
  const [note, setNote] = useState("");
  const [when, setWhen] = useState(localInput(new Date(a.starts_at)));
  const [err, setErr] = useState<string | null>(null);
  const go = async (f: () => Promise<unknown>) => { setErr(null); try { await f(); setMode(null); setNote(""); onChange(); } catch (e) { setErr(e instanceof Error ? e.message : "Something went wrong"); } };
  const open = a.status === "scheduled";
  const overdue = open && new Date(a.starts_at).getTime() + a.duration_minutes * 60000 < Date.now();
  return (
    <li className="rounded-lg border border-slate-100 p-3 text-sm dark:border-slate-700/50">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div>
          <p className="font-medium text-slate-800 dark:text-slate-100">{apptKindLabel(a.kind)}: {a.purpose}</p>
          <p className={`text-xs ${overdue ? "text-rose-600" : "text-slate-500"}`}>{fmtWhen(a.starts_at)} · {a.duration_minutes} min · {a.adviser ?? "Adviser"}{a.attempts > 0 && open ? ` · ${a.attempts} unanswered` : ""}{overdue ? " · time has passed, record what happened" : ""}</p>
          {!open && <p className="text-xs text-slate-500">{a.status === "completed" ? "Completed" : a.status === "cancelled" ? "Cancelled" : "No answer after three tries"}{a.outcome_note ? `: ${a.outcome_note}` : ""}</p>}
        </div>
        {open && (
          <div className="flex flex-wrap gap-1.5">
            <button onClick={() => setMode("complete")} className="btn btn-secondary text-xs"><Phone className="h-3 w-3" /> Done</button>
            <button onClick={() => go(() => updateAppointment(a.id, "no_answer"))} className="btn btn-secondary text-xs">No answer</button>
            <button onClick={() => setMode("reschedule")} className="btn btn-secondary text-xs">Move</button>
            <button onClick={() => setMode("cancel")} className="btn btn-secondary text-xs">Cancel</button>
          </div>
        )}
      </div>
      {mode && (
        <div className="mt-2 flex flex-wrap items-end gap-2">
          {mode === "reschedule" && <input type="datetime-local" value={when} onChange={(e) => setWhen(e.target.value)} className="input w-auto text-sm" aria-label="New time" />}
          <input value={note} onChange={(e) => setNote(e.target.value)} className="input min-w-[14rem] flex-1 text-sm" placeholder={mode === "complete" ? "What was discussed and agreed" : mode === "cancel" ? "Why it was cancelled" : "Reason (optional)"} aria-label="Note" />
          <button onClick={() => go(() => mode === "reschedule" ? updateAppointment(a.id, "reschedule", note, new Date(when).toISOString()) : updateAppointment(a.id, mode, note))} className="btn btn-primary bg-emerald-600 text-xs hover:bg-emerald-700">Save</button>
          <button onClick={() => setMode(null)} className="btn btn-secondary text-xs">Back</button>
        </div>
      )}
      {err && <p className="mt-1 text-xs text-rose-600" role="alert">{err}</p>}
    </li>
  );
}

function ReviewCard({ r, caseId, adviser, onChange }: { r: Review; caseId: string; adviser: string | null; onChange: () => void }) {
  const [statements, setStatements] = useState(r.statements_received_on ?? "");
  const [proposed, setProposed] = useState(r.proposed_payment !== null ? String(r.proposed_payment) : "");
  const [findings, setFindings] = useState(r.findings ?? "");
  const [agreed, setAgreed] = useState<"" | "yes" | "no">(r.client_agreed === null ? "" : r.client_agreed ? "yes" : "no");
  const [note, setNote] = useState("");
  const [booking, setBooking] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const run = async (f: () => Promise<unknown>, ok?: string) => { setErr(null); setMsg(null); try { await f(); if (ok) setMsg(ok); onChange(); } catch (e) { setErr(e instanceof Error ? e.message : "Something went wrong"); } };
  const needsCall = r.status === "call_needed" || r.status === "call_booked";
  return (
    <div className="space-y-3 rounded-xl border border-emerald-200 bg-emerald-50/40 p-3 dark:border-emerald-500/30 dark:bg-emerald-500/5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <p className="text-sm font-bold text-slate-800 dark:text-slate-100"><ClipboardCheck className="mr-1.5 inline h-4 w-4 text-emerald-600" />Annual review, due {fmtDay(r.due_on)}</p>
        <span className="rounded-full bg-white px-2.5 py-0.5 text-xs font-semibold text-slate-700 dark:bg-slate-800 dark:text-slate-200">{REVIEW_STATUS[r.status]}</span>
      </div>
      <div className="grid grid-cols-2 gap-3">
        <label><span className={lbl}>Statements received</span><input type="date" value={statements} onChange={(e) => setStatements(e.target.value)} className="input text-sm" /></label>
        <label><span className={lbl}>Payment the review supports (£ a month)</span><input type="number" step="0.01" min="0" value={proposed} onChange={(e) => setProposed(e.target.value)} className="input text-sm" /></label>
        <label className="col-span-2"><span className={lbl}>What the review found</span><textarea rows={3} value={findings} onChange={(e) => setFindings(e.target.value)} className="input text-sm" placeholder="Income, spending, changes since last review" /></label>
      </div>
      <button disabled={proposed === ""} onClick={() => run(async () => { const st = await recordReview(r.id, statements || null, Number(proposed), findings); setMsg(st === "call_needed" ? "Saved. This is a higher payment, so the client needs a call before anything changes." : "Saved. No increase, so no call is needed."); })} className="btn btn-secondary text-sm disabled:opacity-40">Save findings</button>
      {r.increase_proposed && (
        <div className="rounded-lg bg-amber-50 p-3 text-sm text-amber-900 dark:bg-amber-500/10 dark:text-amber-200">
          <p className="font-semibold">Payment would go from {gbp(r.current_payment)} to {gbp(r.proposed_payment)} a month.</p>
          <p className="text-xs">The client must be phoned and agree before it changes. {r.status === "call_needed" ? "No call is booked yet." : r.status === "call_booked" ? "A call is booked: mark it done when it has happened." : ""}</p>
          {r.status === "call_needed" && !booking && <button onClick={() => setBooking(true)} className="btn btn-primary mt-2 bg-emerald-600 text-xs hover:bg-emerald-700"><CalendarClock className="h-3.5 w-3.5" /> Book the call</button>}
        </div>
      )}
      {booking && <BookForm caseId={caseId} defaultAdviser={adviser} review={r} onDone={() => { setBooking(false); onChange(); }} onCancel={() => setBooking(false)} />}
      {(r.status === "ready_to_complete" || (needsCall && r.call_appointment_id)) && (
        <div className="space-y-2 border-t border-emerald-200 pt-3 dark:border-emerald-500/30">
          {r.increase_proposed && (
            <label className="block"><span className={lbl}>Did the client agree to {gbp(r.proposed_payment)} a month?</span>
              <select value={agreed} onChange={(e) => setAgreed(e.target.value as "" | "yes" | "no")} className="input w-auto text-sm"><option value="">Choose</option><option value="yes">Yes, they agreed</option><option value="no">No, keep the current payment</option></select></label>
          )}
          <label className="block"><span className={lbl}>Outcome of the review</span><input value={note} onChange={(e) => setNote(e.target.value)} className="input text-sm" placeholder="Summary for the file" /></label>
          <button onClick={() => run(() => completeReview(r.id, r.increase_proposed ? (agreed === "" ? null : agreed === "yes") : null, note), "Review completed")} className="btn btn-primary bg-emerald-600 text-sm hover:bg-emerald-700">Complete the review</button>
        </div>
      )}
      {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
      {msg && <p className="text-sm text-emerald-700 dark:text-emerald-400" role="status">{msg}</p>}
    </div>
  );
}

export function CaseAppointments({ caseId, caseData }: { caseId: string; caseData: DebtCase | null }) {
  const { user } = useAuth();
  const appts = useCaseAppointments(caseId);
  const reviews = useCaseReviews(caseId);
  const [booking, setBooking] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const open = reviews.rows.find((r) => r.status !== "completed" && r.status !== "cancelled") ?? null;
  const past = reviews.rows.filter((r) => r.status === "completed");
  const upcoming = appts.rows.filter((a) => a.status === "scheduled").sort((a, b) => a.starts_at.localeCompare(b.starts_at));
  const closed = appts.rows.filter((a) => a.status !== "scheduled").slice(0, 8);
  const reloadAll = () => { appts.reload(); reviews.reload(); };
  const adviser = caseData?.assigned_to ?? user?.id ?? null;

  return (
    <div className="panel space-y-4 p-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="text-sm font-bold text-slate-800 dark:text-slate-100">Appointments and reviews</h3>
        <div className="flex gap-2">
          {!open && <button onClick={async () => { setErr(null); try { await startReview(caseId); reloadAll(); } catch (e) { setErr(e instanceof Error ? e.message : "Could not start"); } }} className="btn btn-secondary text-xs"><ClipboardCheck className="h-3.5 w-3.5" /> Start annual review</button>}
          <button onClick={() => setBooking(true)} className="btn btn-primary bg-emerald-600 text-xs hover:bg-emerald-700"><Plus className="h-3.5 w-3.5" /> Book an appointment</button>
        </div>
      </div>
      {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
      {open && <ReviewCard key={open.id + open.status} r={open} caseId={caseId} adviser={adviser} onChange={reloadAll} />}
      {booking && <BookForm caseId={caseId} defaultAdviser={adviser} onDone={() => { setBooking(false); reloadAll(); }} onCancel={() => setBooking(false)} />}
      {upcoming.length === 0 && !booking ? <p className="text-xs text-slate-400">Nothing booked with this client.</p> : <ul className="space-y-2">{upcoming.map((a) => <ApptRow key={a.id} a={a} onChange={reloadAll} />)}</ul>}
      {closed.length > 0 && <details className="text-xs"><summary className="cursor-pointer text-slate-500">Earlier appointments ({closed.length})</summary><ul className="mt-2 space-y-2">{closed.map((a) => <ApptRow key={a.id} a={a} onChange={reloadAll} />)}</ul></details>}
      {past.length > 0 && <details className="text-xs"><summary className="cursor-pointer text-slate-500">Past reviews ({past.length})</summary>
        <ul className="mt-2 space-y-1">{past.map((r) => <li key={r.id} className="text-slate-600 dark:text-slate-300">{fmtDay(r.completed_at)}: {gbp(r.current_payment)} → {gbp(r.proposed_payment)}{r.increase_proposed ? (r.client_agreed ? ", client agreed" : ", client declined") : ", no increase"}. {r.outcome_note}</li>)}</ul></details>}
    </div>
  );
}
