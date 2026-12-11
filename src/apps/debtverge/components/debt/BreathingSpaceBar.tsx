import { useState } from "react";
import { LifeBuoy, X } from "lucide-react";
import { BS_END_REASONS, BS_KIND_LABEL, endBreathingSpace, setBreathingSpaceEnd, startBreathingSpace, useBreathingSpace } from "@/apps/debtverge/lib/breathing-space-hooks";

const fmt = (s: string) => new Date(s + "T00:00:00").toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });
const today = () => new Date().toISOString().slice(0, 10);

/** Shows an active breathing space on the case, and lets an adviser record or end one. */
export function BreathingSpaceBar({ caseId, onChanged }: { caseId: string; onChanged?: () => void }) {
  const { active, history, reload } = useBreathingSpace(caseId);
  const [modal, setModal] = useState<"start" | "end" | null>(null);
  const [kind, setKind] = useState("standard");
  const [registered, setRegistered] = useState(today());
  const [reference, setReference] = useState("");
  const [note, setNote] = useState("");
  const [reason, setReason] = useState("entered_solution");
  const [endDate, setEndDate] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  const act = async (f: () => Promise<void>) => {
    setBusy(true); setErr(null);
    try { await f(); setModal(null); setNote(""); setReference(""); await reload(); onChanged?.(); }
    catch (e) { setErr(e instanceof Error ? e.message : "Something went wrong"); }
    finally { setBusy(false); }
  };

  return (
    <>
      {active ? (
        <div className="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-xl border border-amber-300 bg-amber-50 px-4 py-2.5 text-sm dark:border-amber-500/40 dark:bg-amber-500/10" role="status">
          <LifeBuoy className="h-4 w-4 shrink-0 text-amber-700 dark:text-amber-300" />
          <div className="min-w-0 flex-1">
            <p className="font-bold text-amber-900 dark:text-amber-200">{BS_KIND_LABEL[active.kind]} in place</p>
            <p className="text-xs text-amber-800 dark:text-amber-300">
              {active.ends_on
                ? <>Protected from {fmt(active.starts_on)} to {fmt(active.ends_on)}{active.days_left !== null && <> · {active.days_left < 0 ? `ended ${-active.days_left} day${active.days_left === -1 ? "" : "s"} ago: record what happened` : `${active.days_left} day${active.days_left === 1 ? "" : "s"} left`}</>}</>
                : <>Protected from {fmt(active.starts_on)}. No end date yet: add one when the crisis treatment ends.</>}
              {active.reference ? ` · Ref ${active.reference}` : ""} · Do not chase the client or take creditor payments from them in this period.
            </p>
          </div>
          {!active.ends_on && (
            <span className="flex items-center gap-1">
              <input type="date" value={endDate} min={active.starts_on} onChange={(e) => setEndDate(e.target.value)} className="input !w-auto !py-1 text-xs" aria-label="Breathing space end date" />
              <button disabled={!endDate || busy} onClick={() => act(() => setBreathingSpaceEnd(active.id, endDate))} className="btn btn-secondary px-2.5 py-1 text-xs">Set end date</button>
            </span>
          )}
          <button onClick={() => { setErr(null); setModal("end"); }} className="btn btn-secondary px-2.5 py-1 text-xs">End it</button>
        </div>
      ) : (
        <div className="flex justify-end">
          <button onClick={() => { setErr(null); setModal("start"); }} className="inline-flex items-center gap-1.5 text-xs font-semibold text-slate-500 hover:text-emerald-700 dark:text-slate-400">
            <LifeBuoy className="h-3.5 w-3.5" /> Record breathing space{history.length > 0 ? ` (${history.length} earlier)` : ""}
          </button>
        </div>
      )}

      {modal && (
        <div className="fixed inset-0 z-[70] flex items-center justify-center bg-black/40 p-4" onClick={() => setModal(null)}>
          <div role="dialog" aria-modal="true" className="w-full max-w-md space-y-3 rounded-2xl bg-white p-5 shadow-2xl dark:bg-slate-900" onClick={(e) => e.stopPropagation()}>
            <div className="flex items-center justify-between">
              <h3 className="text-base font-bold text-slate-900 dark:text-slate-100">{modal === "start" ? "Record a breathing space" : "End the breathing space"}</h3>
              <button onClick={() => setModal(null)} className="btn btn-ghost p-1.5" aria-label="Close"><X className="h-4 w-4" /></button>
            </div>
            {modal === "start" ? (
              <>
                <p className="text-xs text-slate-500">Register the breathing space with the Insolvency Service first, then record it here. This does not register it for you.</p>
                <label className="block text-xs font-semibold">Type
                  <select value={kind} onChange={(e) => setKind(e.target.value)} className="input mt-1">
                    <option value="standard">Standard (60 days)</option>
                    <option value="mental_health_crisis">Mental health crisis (until treatment ends, plus 30 days)</option>
                  </select>
                </label>
                <label className="block text-xs font-semibold">Date it was registered
                  <input type="date" max={today()} value={registered} onChange={(e) => setRegistered(e.target.value)} className="input mt-1" />
                </label>
                <label className="block text-xs font-semibold">Reference (optional)
                  <input value={reference} maxLength={100} onChange={(e) => setReference(e.target.value)} className="input mt-1" />
                </label>
                <label className="block text-xs font-semibold">Note (optional)
                  <textarea value={note} maxLength={1000} onChange={(e) => setNote(e.target.value)} rows={2} className="input mt-1" />
                </label>
                {err && <p className="rounded-lg bg-rose-50 px-3 py-2 text-xs text-rose-700">{err}</p>}
                <div className="flex justify-end gap-2">
                  <button onClick={() => setModal(null)} className="btn btn-secondary">Cancel</button>
                  <button disabled={busy || !registered} onClick={() => act(() => startBreathingSpace({ caseId, kind, registeredOn: registered, reference, note }))} className="btn btn-primary">Record breathing space</button>
                </div>
              </>
            ) : (
              <>
                <label className="block text-xs font-semibold">Why did it end?
                  <select value={reason} onChange={(e) => setReason(e.target.value)} className="input mt-1">
                    {BS_END_REASONS.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
                  </select>
                </label>
                <label className="block text-xs font-semibold">Note {reason === "other" ? "" : "(optional)"}
                  <textarea value={note} maxLength={1000} onChange={(e) => setNote(e.target.value)} rows={2} className="input mt-1" />
                </label>
                {err && <p className="rounded-lg bg-rose-50 px-3 py-2 text-xs text-rose-700">{err}</p>}
                <div className="flex justify-end gap-2">
                  <button onClick={() => setModal(null)} className="btn btn-secondary">Cancel</button>
                  <button disabled={busy || !active} onClick={() => active && act(() => endBreathingSpace(active.id, reason, note))} className="btn btn-primary">End breathing space</button>
                </div>
              </>
            )}
          </div>
        </div>
      )}
    </>
  );
}
