import { useEffect, useState } from "react";
import { Loader2, X } from "lucide-react";
import { bookAppointment, isWorking, KINDS, whyBusy, NeedsConfirm, openReviewForCase, searchCases, type CalEvent, type Member, type ToBook } from "../lib/calendar-api";
import { dayLabel, fromLondon, hhmm, toMin } from "../lib/london";

export interface BookDraft { ymd: string; minute: number; adviserId: string; review?: ToBook | null }

export function BookPanel({ draft, members, events, onClose, onBooked }: { draft: BookDraft; members: Member[]; events: CalEvent[]; onClose: () => void; onBooked: () => void }) {
  const [q, setQ] = useState(draft.review ? `${draft.review.client}` : "");
  const [hits, setHits] = useState<{ id: string; case_number: string; debtor_name: string }[]>([]);
  const [chosen, setChosen] = useState<{ id: string; label: string } | null>(draft.review ? { id: draft.review.case_id, label: `${draft.review.client} · ${draft.review.case_number}` } : null);
  const [review, setReview] = useState<{ id: string; due_on: string } | null>(draft.review ? { id: draft.review.id, due_on: draft.review.due_on } : null);
  const [kind, setKind] = useState("annual_review_call");
  const [date, setDate] = useState(draft.ymd); const [time, setTime] = useState(hhmm(draft.minute));
  const [mins, setMins] = useState(60); const [who, setWho] = useState(draft.adviserId);
  const [purpose, setPurpose] = useState("Annual review call"); const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null); const [confirm, setConfirm] = useState<string | null>(null);

  useEffect(() => { if (chosen) return; const t = setTimeout(() => void searchCases(q).then(setHits), 200); return () => clearTimeout(t); }, [q, chosen]);
  useEffect(() => { if (!chosen || review) return; void openReviewForCase(chosen.id).then(setReview).catch(() => setReview(null)); }, [chosen, review]);
  const pickKind = (k: string) => { setKind(k); setPurpose(KINDS.find(([x]) => x === k)?.[1] ?? ""); };

  const member = members.find((m) => m.id === who);
  const hint = !isWorking(member, date, toMin(time), mins) ? `${member?.name ?? "That adviser"} is not working then.` : null;

  const submit = async (force: boolean) => {
    if (!chosen) { setErr("Choose a client first."); return; }
    setBusy(true); setErr(null); setConfirm(null);
    try {
      await bookAppointment({ caseId: chosen.id, kind, start: fromLondon(date, toMin(time)), minutes: mins, adviser: who, purpose: purpose.trim() || "Appointment", review: kind === "annual_review_call" ? review?.id ?? null : null, force });
      onBooked();
    } catch (e) { if (e instanceof NeedsConfirm) setConfirm(e.message); else setErr(e instanceof Error ? e.message : "Could not book that"); }
    setBusy(false);
  };
  const lab = "mb-1 block text-xs font-medium text-slate-600";
  const inp = "w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm outline-none focus:border-emerald-600 focus:ring-2 focus:ring-emerald-600/20";
  return (
    <aside className="fixed inset-y-0 right-0 z-40 flex w-full max-w-md flex-col border-l border-slate-200 bg-white shadow-2xl" aria-label="Book an appointment">
      <div className="flex items-center justify-between border-b border-slate-200 px-5 py-4"><h2 className="text-lg font-semibold">Book an appointment</h2><button onClick={onClose} aria-label="Close" className="rounded p-1 hover:bg-slate-100"><X className="h-5 w-5" /></button></div>
      <div className="flex-1 space-y-4 overflow-y-auto px-5 py-4">
        <div>
          <label className={lab} htmlFor="cl">Client</label>
          {chosen ? (
            <div className="flex items-center justify-between rounded-lg border border-emerald-300 bg-emerald-50 px-3 py-2 text-sm"><span>{chosen.label}</span><button onClick={() => { setChosen(null); setReview(null); setQ(""); }} className="text-xs underline">Change</button></div>
          ) : (
            <>
              <input id="cl" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search by name or case number" className={inp} autoFocus />
              {hits.length > 0 && <ul className="mt-1 divide-y divide-slate-100 rounded-lg border border-slate-200">{hits.map((h) => <li key={h.id}><button onClick={() => { setChosen({ id: h.id, label: `${h.debtor_name} · ${h.case_number}` }); setHits([]); }} className="w-full px-3 py-2 text-left text-sm hover:bg-slate-50">{h.debtor_name} <span className="text-slate-500">{h.case_number}</span></button></li>)}</ul>}
            </>
          )}
          {review && kind === "annual_review_call" && <p className="mt-1.5 text-xs text-emerald-700">This will be linked to the annual review due {dayLabel(review.due_on)}.</p>}
        </div>
        <div><label className={lab} htmlFor="kd">What is it?</label><select id="kd" value={kind} onChange={(e) => pickKind(e.target.value)} className={inp}>{KINDS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></div>
        <div className="grid grid-cols-2 gap-3">
          <div><label className={lab} htmlFor="dt">Date</label><input id="dt" type="date" value={date} onChange={(e) => setDate(e.target.value)} className={inp} /></div>
          <div><label className={lab} htmlFor="tm">Time (UK)</label><input id="tm" type="time" step={300} value={time} onChange={(e) => setTime(e.target.value)} className={inp} /></div>
        </div>
        <div className="grid grid-cols-2 gap-3">
          <div><label className={lab} htmlFor="ln">Length</label><select id="ln" value={mins} onChange={(e) => setMins(+e.target.value)} className={inp}>{[15, 30, 45, 60, 90, 120].map((m) => <option key={m} value={m}>{m} minutes</option>)}</select></div>
          <div><label className={lab} htmlFor="ad">Adviser</label><select id="ad" value={who} onChange={(e) => setWho(e.target.value)} className={inp}>{[...members].map((m) => ({ m, why: whyBusy(m, events, date, toMin(time), mins) })).sort((a, b) => Number(!!a.why) - Number(!!b.why) || a.m.name.localeCompare(b.m.name)).map(({ m, why }) => <option key={m.id} value={m.id}>{m.name} {why ? `— ${why}` : "— free"}</option>)}</select></div>
        </div>
        {hint && <p className="rounded-lg bg-amber-50 px-3 py-2 text-sm text-amber-900">{hint}</p>}
        <div><label className={lab} htmlFor="pp">Note for the adviser</label><textarea id="pp" value={purpose} onChange={(e) => setPurpose(e.target.value)} rows={2} className={inp} /></div>
        {err && <p role="alert" className="rounded-lg bg-rose-50 px-3 py-2 text-sm text-rose-800">{err}</p>}
        {confirm && (
          <div role="alert" className="rounded-lg bg-amber-50 px-3 py-2 text-sm text-amber-900">
            <p>{confirm}.</p>
            <button onClick={() => void submit(true)} className="mt-2 rounded-lg bg-amber-600 px-3 py-1.5 text-sm font-medium text-white hover:bg-amber-700">Book it anyway</button>
          </div>
        )}
      </div>
      <div className="border-t border-slate-200 px-5 py-4">
        <button onClick={() => void submit(false)} disabled={busy || !chosen} className="flex w-full items-center justify-center gap-2 rounded-lg bg-emerald-700 px-4 py-2.5 font-medium text-white hover:bg-emerald-800 disabled:opacity-50">{busy && <Loader2 className="h-4 w-4 animate-spin" />} Book appointment</button>
      </div>
    </aside>
  );
}
