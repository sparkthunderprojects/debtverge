import { useState } from "react";
import { Skeleton } from "@/core/ui";
import { CHANNEL_LABEL, PRIORITY_LABEL, useReport, useReportExtra, type Priority } from "../lib/desk-hooks";

function Stat({ label, value, note }: { label: string; value: string; note?: string }) {
  return (
    <div className="panel !p-4">
      <p className="text-xs text-slate-500">{label}</p>
      <p className="mt-1 text-2xl font-semibold text-slate-900 dark:text-slate-100">{value}</p>
      {note && <p className="mt-0.5 text-xs text-slate-400">{note}</p>}
    </div>
  );
}

function minutes(m: number | null) {
  if (m === null) return "No data";
  if (m < 60) return `${m} min`;
  return `${(m / 60).toFixed(1)} hours`;
}

function Bars({ rows }: { rows: { label: string; value: number }[] }) {
  const max = Math.max(1, ...rows.map((r) => r.value));
  if (rows.length === 0) return <p className="text-sm text-slate-500">Nothing in this period.</p>;
  return (
    <ul className="space-y-2">
      {rows.map((r) => (
        <li key={r.label} className="text-sm">
          <div className="flex justify-between"><span className="text-slate-700 dark:text-slate-200">{r.label}</span><span className="text-slate-500">{r.value}</span></div>
          <div className="mt-1 h-2 rounded-full bg-slate-100 dark:bg-slate-700"><div className="h-2 rounded-full bg-blue-600" style={{ width: `${(r.value / max) * 100}%` }} /></div>
        </li>
      ))}
    </ul>
  );
}

export function ReportsPage() {
  const [days, setDays] = useState(30);
  const { data, error } = useReport(days);
  const extra = useReportExtra(days);
  const maxDay = Math.max(1, ...(data?.per_day.map((d) => Math.max(d.created, d.solved)) ?? [1]));
  return (
    <div className="h-full overflow-y-auto p-4 md:p-6">
      <div className="mx-auto max-w-5xl space-y-5">
        <div className="flex items-center gap-3">
          <h2 className="flex-1 text-base font-semibold text-slate-900 dark:text-slate-100">Reports</h2>
          <select className="input !w-auto" value={days} onChange={(e) => setDays(Number(e.target.value))} aria-label="Period">
            <option value={7}>Last 7 days</option><option value={30}>Last 30 days</option><option value={90}>Last 90 days</option>
          </select>
        </div>
        {error && <p className="text-sm text-rose-600">{error}</p>}
        {!data && !error && <div className="grid gap-3 sm:grid-cols-4">{[0, 1, 2, 3].map((i) => <Skeleton key={i} className="h-24" />)}</div>}
        {data && (
          <>
            <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
              <Stat label="Tickets received" value={String(data.created)} note={`Last ${data.days} days`} />
              <Stat label="Tickets solved" value={String(data.solved)} note={`Last ${data.days} days`} />
              <Stat label="Open now" value={String(data.open_now)} note={`${data.unanswered_now} not answered yet`} />
              <Stat label="Replies overdue now" value={String(data.overdue_now)} note="Past the target for their priority" />
              <Stat label="Average first reply" value={minutes(data.avg_first_reply_minutes)} />
              <Stat label="Average time to solve" value={data.avg_solve_hours === null ? "No data" : `${data.avg_solve_hours} hours`} />
              <Stat label="First replies on target" value={data.replied_in_target_pct === null ? "No data" : `${data.replied_in_target_pct}%`} />
            </div>
            <div className="panel !p-4">
              <h3 className="mb-3 text-sm font-semibold text-slate-900 dark:text-slate-100">Received and solved each day</h3>
              <div className="flex h-32 items-end gap-1" role="img" aria-label="Bar chart of tickets received and solved each day">
                {data.per_day.map((d) => (
                  <div key={d.day} className="flex h-full min-w-0 flex-1 flex-col justify-end" title={`${d.day}: ${d.created} received, ${d.solved} solved`}>
                    <div className="flex h-full items-end justify-center gap-px">
                      <div className="w-1/2 rounded-t bg-blue-600" style={{ height: `${(d.created / maxDay) * 100}%` }} />
                      <div className="w-1/2 rounded-t bg-emerald-500" style={{ height: `${(d.solved / maxDay) * 100}%` }} />
                    </div>
                  </div>
                ))}
              </div>
              <p className="mt-2 text-xs text-slate-500"><span className="text-blue-600">Blue</span> received, <span className="text-emerald-600">green</span> solved.</p>
            </div>
            <div className="grid gap-4 md:grid-cols-2">
              <div className="panel !p-4"><h3 className="mb-3 text-sm font-semibold">By agent</h3>
                <Bars rows={data.by_agent.map((a) => ({ label: `${a.agent} (${a.open} open, ${a.solved} solved)`, value: a.open + a.solved }))} /></div>
              <div className="panel !p-4"><h3 className="mb-3 text-sm font-semibold">By team</h3>
                <Bars rows={data.by_team.map((t) => ({ label: t.team, value: t.tickets }))} /></div>
              <div className="panel !p-4"><h3 className="mb-3 text-sm font-semibold">By priority</h3>
                <Bars rows={(Object.keys(PRIORITY_LABEL) as Priority[]).filter((p) => data.by_priority[p]).map((p) => ({ label: PRIORITY_LABEL[p], value: data.by_priority[p] }))} /></div>
              <div className="panel !p-4"><h3 className="mb-3 text-sm font-semibold">By how it came in</h3>
                <Bars rows={Object.entries(data.by_channel).map(([k, v]) => ({ label: CHANNEL_LABEL[k] ?? k, value: v }))} /></div>
              <div className="panel !p-4 md:col-span-2"><h3 className="mb-3 text-sm font-semibold">Most used tags</h3>
                <Bars rows={data.top_tags.map((t) => ({ label: t.tag, value: t.n }))} /></div>
              {extra && (
                <>
                  <div className="panel !p-4"><h3 className="mb-1 text-sm font-semibold">Customer ratings</h3>
                    <p className="mb-3 text-xs text-slate-500">{extra.csat_count === 0 ? "No ratings in this period." : `${extra.csat_avg} out of 5 from ${extra.csat_count} rating${extra.csat_count === 1 ? "" : "s"}`}</p>
                    <Bars rows={[5, 4, 3, 2, 1].filter((n) => extra.csat_spread[String(n)]).map((n) => ({ label: `${n} star${n === 1 ? "" : "s"}`, value: extra.csat_spread[String(n)] }))} />
                    {extra.csat_recent.map((r) => <p key={r.number} className="mt-2 text-xs text-slate-600 dark:text-slate-300">#{r.number} ({r.score}/5): "{r.comment}"</p>)}
                  </div>
                  <div className="panel !p-4"><h3 className="mb-3 text-sm font-semibold">Most read help articles</h3>
                    <Bars rows={extra.top_articles.map((a) => ({ label: `${a.title} (${a.yes} helpful, ${a.no} not)`, value: a.views }))} />
                    {extra.follow_ups > 0 && <p className="mt-3 text-xs text-slate-500">{extra.follow_ups} ticket{extra.follow_ups === 1 ? " is" : "s are"} snoozed.</p>}
                  </div>
                </>
              )}
            </div>
          </>
        )}
      </div>
    </div>
  );
}
