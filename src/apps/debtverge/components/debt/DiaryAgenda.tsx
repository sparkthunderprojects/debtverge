import { useMemo } from "react";
import { AlertTriangle, CalendarClock, ClipboardCheck, Phone } from "lucide-react";
import { apptKindLabel, REVIEW_STATUS, useDashAppts, useMissedAppts, useOpenReviews } from "@/apps/debtverge/lib/appointment-hooks";

const time = (iso: string) => new Date(iso).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });
const dayLabel = (iso: string) => new Date(iso).toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short" });
const dayKey = (iso: string) => new Date(iso).toDateString();

/** The adviser's diary: today's appointments, anything missed, upcoming days, and annual reviews waiting. Managers see the whole team's. */
export function DiaryAgenda({ everyone, onOpenCase }: { everyone: boolean; onOpenCase: (id: string) => void }) {
  const range = useMemo(() => { const f = new Date(); f.setHours(0, 0, 0, 0); const t = new Date(f.getTime() + 8 * 86400000); return { from: f.toISOString(), to: t.toISOString() }; }, []);
  const appts = useDashAppts(range.from, range.to, everyone);
  const missed = useMissedAppts(everyone);
  const reviews = useOpenReviews(everyone);
  const todayKey = new Date().toDateString();
  const today = appts.rows.filter((a) => dayKey(a.starts_at) === todayKey && !a.is_overdue);
  const later = appts.rows.filter((a) => dayKey(a.starts_at) !== todayKey && new Date(a.starts_at) > new Date());
  const needsCall = reviews.rows.filter((r) => r.status === "call_needed");
  const who = (name: string | null) => (everyone && name ? ` · ${name}` : "");

  const Row = ({ id, caseId, title, sub, tone }: { id: string; caseId: string; title: string; sub: string; tone?: "rose" | "amber" }) => (
    <li key={id}><button onClick={() => onOpenCase(caseId)} className="flex w-full items-start gap-3 rounded-lg px-3 py-2 text-left hover:bg-slate-50 dark:hover:bg-slate-700/50">
      <span className={`mt-1.5 h-2 w-2 shrink-0 rounded-full ${tone === "rose" ? "bg-rose-500" : tone === "amber" ? "bg-amber-500" : "bg-emerald-500"}`} />
      <span className="min-w-0 flex-1"><span className="block truncate text-sm font-semibold text-slate-800 dark:text-slate-100">{title}</span><span className="block truncate text-[11px] text-slate-500">{sub}</span></span>
    </button></li>
  );

  return (
    <div className="grid gap-4 lg:grid-cols-2">
      <div className="panel p-2 lg:col-span-2">
        <div className="flex items-center justify-between px-3 py-2">
          <h3 className="flex items-center gap-2 text-sm font-bold text-slate-800 dark:text-slate-100"><CalendarClock className="h-4 w-4 text-emerald-600" />{everyone ? "Team diary today" : "My diary today"}</h3>
          <span className="rounded-full bg-slate-100 px-2 py-0.5 text-[11px] font-bold text-slate-500 dark:bg-slate-700 dark:text-slate-300">{today.length}</span>
        </div>
        {today.length === 0 ? <p className="px-3 pb-3 text-xs text-slate-400">No appointments left today.</p> : (
          <ul>{today.map((a) => <Row key={a.id} id={a.id} caseId={a.case_id} title={`${time(a.starts_at)}  ${a.client}`} sub={`${apptKindLabel(a.kind)} · ${a.purpose} · ${a.duration_minutes} min${who(a.adviser)}`} />)}</ul>
        )}
      </div>
      {missed.rows.length > 0 && (
        <div className="panel border-rose-200 p-2 dark:border-rose-500/40">
          <div className="flex items-center justify-between px-3 py-2"><h3 className="flex items-center gap-2 text-sm font-bold text-rose-700 dark:text-rose-300"><AlertTriangle className="h-4 w-4" />Time has passed, not recorded</h3><span className="text-[11px] font-bold text-rose-600">{missed.rows.length}</span></div>
          <ul className="max-h-60 overflow-y-auto">{missed.rows.map((a) => <Row key={a.id} id={a.id} caseId={a.case_id} tone="rose" title={`${a.client}: ${apptKindLabel(a.kind)}`} sub={`${dayLabel(a.starts_at)} ${time(a.starts_at)} · ${a.purpose}${who(a.adviser)}`} />)}</ul>
        </div>
      )}
      <div className="panel p-2">
        <div className="flex items-center justify-between px-3 py-2"><h3 className="flex items-center gap-2 text-sm font-bold text-slate-800 dark:text-slate-100"><ClipboardCheck className="h-4 w-4 text-emerald-600" />Annual reviews</h3><span className="rounded-full bg-slate-100 px-2 py-0.5 text-[11px] font-bold text-slate-500 dark:bg-slate-700 dark:text-slate-300">{reviews.rows.length}</span></div>
        {reviews.rows.length === 0 ? <p className="px-3 pb-3 text-xs text-slate-400">No reviews in progress.</p> : (
          <ul className="max-h-60 overflow-y-auto">
            {needsCall.length > 0 && <li className="px-3 pb-1 text-[11px] font-semibold text-amber-700 dark:text-amber-400"><Phone className="mr-1 inline h-3 w-3" />{needsCall.length} need a call booked before the payment can change</li>}
            {reviews.rows.map((r) => <Row key={r.id} id={r.id} caseId={r.case_id} tone={r.status === "call_needed" ? "amber" : undefined} title={r.client} sub={`${REVIEW_STATUS[r.status]} · due ${new Date(r.due_on + "T00:00:00").toLocaleDateString("en-GB", { day: "numeric", month: "short" })}${who(r.adviser)}`} />)}
          </ul>
        )}
      </div>
      <div className="panel p-2">
        <div className="flex items-center justify-between px-3 py-2"><h3 className="text-sm font-bold text-slate-800 dark:text-slate-100">Coming up this week</h3><span className="rounded-full bg-slate-100 px-2 py-0.5 text-[11px] font-bold text-slate-500 dark:bg-slate-700 dark:text-slate-300">{later.length}</span></div>
        {later.length === 0 ? <p className="px-3 pb-3 text-xs text-slate-400">Nothing booked for the next week.</p> : (
          <ul className="max-h-60 overflow-y-auto">{later.map((a) => <Row key={a.id} id={a.id} caseId={a.case_id} title={`${dayLabel(a.starts_at)} ${time(a.starts_at)}  ${a.client}`} sub={`${apptKindLabel(a.kind)} · ${a.purpose}${who(a.adviser)}`} />)}</ul>
        )}
      </div>
    </div>
  );
}
