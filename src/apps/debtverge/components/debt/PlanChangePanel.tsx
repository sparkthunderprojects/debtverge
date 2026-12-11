import { useState } from "react";
import { History } from "lucide-react";
import { PLAN_REASONS, changePaymentPlan, usePlanHistory, useCaseReviews } from "@/apps/debtverge/lib/appointment-hooks";

const when = (iso: string) => new Date(iso).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });
const gbp = (n: number | null) => (n === null ? "none" : `£${Number(n).toFixed(2)}`);
const reasonLabel = (r: string) => (r === "initial_setup" ? "First set up" : PLAN_REASONS.find(([k]) => k === r)?.[1] ?? r);

export interface PlanValues { amount: number; frequency: string; day: string; nextDue: string }

/** Asks why a payment plan is changing, and refuses a higher payment unless the client has agreed. Shown only when a schedule already exists. */
export function PlanChangeForm({ caseId, values, currentAmount, onDone, onCancel }: { caseId: string; values: PlanValues; currentAmount: number | null; onDone: () => void; onCancel: () => void }) {
  const reviews = useCaseReviews(caseId);
  const agreed = reviews.rows.filter((r) => r.status === "completed" && r.client_agreed === true);
  const [reason, setReason] = useState("client_request");
  const [note, setNote] = useState("");
  const [review, setReview] = useState("");
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const increase = currentAmount !== null && values.amount > currentAmount;
  const submit = async () => {
    setBusy(true); setErr(null);
    try { await changePaymentPlan({ caseId, ...values, reason: review ? "annual_review" : reason, note, reviewId: review || null }); onDone(); }
    catch (e) { setErr(e instanceof Error ? e.message : "Could not change the plan"); }
    finally { setBusy(false); }
  };
  return (
    <div className="mt-3 space-y-3 rounded-xl border border-sky-200 bg-sky-50/50 p-3 dark:border-sky-500/30 dark:bg-sky-500/5" role="group" aria-label="Why is the plan changing?">
      <p className="text-sm font-semibold text-slate-800 dark:text-slate-100">
        {currentAmount !== null && values.amount !== currentAmount ? `Payment goes from ${gbp(currentAmount)} to ${gbp(values.amount)}.` : "The schedule details are changing."} This is recorded on the case.
      </p>
      {increase && <p className="rounded-lg bg-amber-50 p-2 text-xs text-amber-900 dark:bg-amber-500/10 dark:text-amber-200">A higher payment needs the client's agreement. Link the completed review where they agreed, or choose "Client asked for it" and say how they asked.</p>}
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <label className="block"><span className="mb-1 block text-xs font-semibold text-slate-500">Reason</span>
          <select value={review ? "annual_review" : reason} disabled={!!review} onChange={(e) => setReason(e.target.value)} className="input text-sm">{PLAN_REASONS.map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
        {agreed.length > 0 && <label className="block"><span className="mb-1 block text-xs font-semibold text-slate-500">Completed review the client agreed to</span>
          <select value={review} onChange={(e) => setReview(e.target.value)} className="input text-sm"><option value="">None</option>{agreed.map((r) => <option key={r.id} value={r.id}>Review of {r.completed_at ? when(r.completed_at) : ""}: {gbp(r.proposed_payment)}</option>)}</select></label>}
        <label className="block sm:col-span-2"><span className="mb-1 block text-xs font-semibold text-slate-500">Note</span>
          <input value={note} onChange={(e) => setNote(e.target.value)} className="input text-sm" placeholder="What changed and who agreed" /></label>
      </div>
      {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
      <div className="flex gap-2">
        <button onClick={submit} disabled={busy} className="btn btn-primary bg-sky-600 text-sm hover:bg-sky-700 disabled:opacity-40">Confirm the change</button>
        <button onClick={onCancel} className="btn btn-secondary text-sm">Cancel</button>
      </div>
    </div>
  );
}

export function PlanHistory({ caseId }: { caseId: string }) {
  const h = usePlanHistory(caseId);
  if (h.rows.length === 0) return null;
  return (
    <div className="panel p-4">
      <h3 className="mb-3 flex items-center gap-2 text-sm font-bold text-slate-800 dark:text-slate-100"><History className="h-4 w-4 text-slate-400" />Changes to the payment plan</h3>
      <ul className="space-y-2">
        {h.rows.map((c) => (
          <li key={c.id} className="text-sm">
            <p className="font-medium text-slate-800 dark:text-slate-100">{c.old_amount === null ? `Set up at ${gbp(c.new_amount)}` : c.old_amount === c.new_amount ? "Dates or frequency changed" : `${gbp(c.old_amount)} → ${gbp(c.new_amount)}`}<span className="ml-2 text-xs font-normal text-slate-400">{reasonLabel(c.reason)}{c.review_id ? ", after a review" : ""}</span></p>
            <p className="text-xs text-slate-500">{when(c.changed_at)} · {c.who ?? "Adviser"}{c.note ? ` · ${c.note}` : ""}</p>
          </li>
        ))}
      </ul>
    </div>
  );
}
