import { useState } from "react";
import { X, BarChart3 } from "lucide-react";
import { useCommsReport, isoDay, type CommsReport } from "@/apps/debtverge/lib/comms-report-hooks";

const DAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const BANDS = ["00", "02", "04", "06", "08", "10", "12", "14", "16", "18", "20", "22"];

function mins(v: number | null): string {
  if (v === null || v === undefined) return "–";
  if (v >= 120) return `${(v / 60).toFixed(1)} h`;
  return `${v} min`;
}
const pct = (v: number | null) => (v === null || v === undefined ? "–" : `${v}%`);

function Stat({ label, value, hint }: { label: string; value: string | number; hint?: string }) {
  return (
    <div className="rounded-xl border border-slate-200 p-3 dark:border-slate-700">
      <p className="text-[10px] font-semibold uppercase tracking-wide text-slate-400">{label}</p>
      <p className="mt-1 text-xl font-semibold text-slate-800 dark:text-slate-100">{value}</p>
      {hint && <p className="mt-0.5 text-[10px] text-slate-400">{hint}</p>}
    </div>
  );
}

function HeatGrid({ heat }: { heat: CommsReport["heat"] }) {
  const max = Math.max(1, ...heat.map((h) => h.n));
  const cell = new Map(heat.map((h) => [`${h.dow}-${h.band}`, h.n]));
  return (
    <div className="overflow-x-auto">
      <table className="text-[10px]">
        <thead><tr><th />{BANDS.map((b) => <th key={b} className="px-1 font-normal text-slate-400">{b}</th>)}</tr></thead>
        <tbody>
          {DAYS.map((d, di) => (
            <tr key={d}>
              <td className="pr-2 text-slate-500">{d}</td>
              {BANDS.map((_, bi) => {
                const n = cell.get(`${di}-${bi}`) ?? 0;
                return (
                  <td key={bi} className="p-0.5">
                    <div title={`${d} ${BANDS[bi]}:00 to ${String((bi * 2 + 2) % 24).padStart(2, "0")}:00 · ${n} client message${n === 1 ? "" : "s"}`}
                      className="h-5 w-7 rounded bg-blue-500" style={{ opacity: n === 0 ? 0.06 : 0.2 + 0.8 * (n / max) }} />
                  </td>
                );
              })}
            </tr>
          ))}
        </tbody>
      </table>
      <p className="mt-1 text-[10px] text-slate-400">When client messages arrive, UK time, in two-hour bands.</p>
    </div>
  );
}

/** Manager-only communications report for a date range. */
export function ReportsPanel({ onClose }: { onClose: () => void }) {
  const today = new Date();
  const [from, setFrom] = useState(isoDay(new Date(today.getFullYear(), today.getMonth(), today.getDate() - 29)));
  const [to, setTo] = useState(isoDay(today));
  const { report, loading, error } = useCommsReport(from, to);
  const t = report?.totals;

  function preset(days: number) {
    const e = new Date(); setTo(isoDay(e)); setFrom(isoDay(new Date(e.getFullYear(), e.getMonth(), e.getDate() - (days - 1))));
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40 p-4">
      <div className="flex max-h-[90vh] w-full max-w-4xl flex-col rounded-2xl bg-white shadow-xl dark:bg-slate-900">
        <div className="flex items-center justify-between border-b border-slate-200 px-4 py-3 dark:border-slate-700">
          <h2 className="flex items-center gap-2 text-sm font-semibold"><BarChart3 className="h-4 w-4" /> Communications report</h2>
          <button onClick={onClose} aria-label="Close"><X className="h-4 w-4" /></button>
        </div>
        <div className="flex flex-wrap items-center gap-2 border-b border-slate-100 px-4 py-2 text-xs dark:border-slate-800">
          <input type="date" value={from} max={to} onChange={(e) => e.target.value && setFrom(e.target.value)} className="input w-36 text-xs" />
          <span className="text-slate-400">to</span>
          <input type="date" value={to} min={from} onChange={(e) => e.target.value && setTo(e.target.value)} className="input w-36 text-xs" />
          {[7, 30, 90].map((d) => <button key={d} onClick={() => preset(d)} className="rounded-lg px-2 py-1 text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800">Last {d} days</button>)}
        </div>
        <div className="space-y-5 overflow-y-auto p-4">
          {error && <p className="text-xs text-rose-600">Could not load the report: {error}</p>}
          {loading && <p className="text-xs text-slate-400">Loading…</p>}
          {report && t && !loading && (
            <>
              <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
                <Stat label="New conversations" value={t.new_conversations} />
                <Stat label="Client messages" value={t.client_messages} />
                <Stat label="Agent replies" value={t.agent_replies} hint="Not counting failed sends or private notes" />
                <Stat label="Answered" value={pct(t.answered_pct)} hint="Client messages that got a reply" />
                <Stat label="Average response" value={mins(t.avg_response_minutes)} hint={`Median ${mins(t.median_response_minutes)}`} />
                <Stat label="Average first reply" value={t.avg_first_reply_hours === null ? "–" : `${t.avg_first_reply_hours} h`} hint="New conversations only" />
                <Stat label="First reply within 1 hour" value={pct(t.first_reply_within_1h_pct)} />
                <Stat label="Still waiting" value={t.waiting_no_reply} hint="New conversations with no reply yet" />
              </div>
              <section><h3 className="mb-2 text-xs font-semibold">Busiest times</h3><HeatGrid heat={report.heat} /></section>
              <div className="grid gap-5 sm:grid-cols-2">
                <section>
                  <h3 className="mb-2 text-xs font-semibold">Conversations by tag</h3>
                  {report.tags.length === 0 ? <p className="text-xs text-slate-400">Nothing in this range.</p> : (
                    <ul className="space-y-1 text-xs">{report.tags.map((x) => <li key={x.tag} className="flex justify-between"><span>{x.tag}</span><span className="text-slate-500">{x.n}</span></li>)}</ul>
                  )}
                </section>
                <section>
                  <h3 className="mb-2 text-xs font-semibold">Client messages by channel</h3>
                  {report.channels.length === 0 ? <p className="text-xs text-slate-400">Nothing in this range.</p> : (
                    <ul className="space-y-1 text-xs">{report.channels.map((x) => <li key={x.channel} className="flex justify-between"><span>{x.channel}</span><span className="text-slate-500">{x.n}</span></li>)}</ul>
                  )}
                </section>
              </div>
              <section>
                <h3 className="mb-2 text-xs font-semibold">Teammates</h3>
                {report.teammates.length === 0 ? <p className="text-xs text-slate-400">No replies in this range.</p> : (
                  <table className="w-full text-xs">
                    <thead><tr className="text-left text-[10px] uppercase tracking-wide text-slate-400"><th className="py-1">Name</th><th>Replies</th><th>Conversations</th><th>Share</th><th>Avg response</th></tr></thead>
                    <tbody>{report.teammates.map((m) => (
                      <tr key={m.name} className="border-t border-slate-100 dark:border-slate-800"><td className="py-1">{m.name}</td><td>{m.replies}</td><td>{m.conversations}</td><td>{pct(m.share_pct)}</td><td>{mins(m.avg_response_minutes)}</td></tr>
                    ))}</tbody>
                  </table>
                )}
                <p className="mt-2 text-[10px] text-slate-400">Response time is measured from each client message to the next reply from your team, and replies are looked for up to 14 days after the range ends. Teammates are named as recorded on each reply.</p>
              </section>
            </>
          )}
        </div>
      </div>
    </div>
  );
}
