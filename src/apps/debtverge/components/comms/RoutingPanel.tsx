import { useEffect, useState } from "react";
import { X, Users, Plus, Pencil, Inbox } from "lucide-react";
import {
  useRouting, loadOrgMembers, saveGroup, setAvailability, claimCase,
  type RoutingGroup, type OrgMember,
} from "@/apps/debtverge/lib/routing-hooks";
import { relativeTime } from "@/core/format";

// Routing: my availability, the firm's groups, and the queue of cases waiting for someone to take them.

const DAYS = [[1, "Mon"], [2, "Tue"], [3, "Wed"], [4, "Thu"], [5, "Fri"], [6, "Sat"], [7, "Sun"]] as const;
const sel = "rounded-lg border border-slate-200 bg-white px-1.5 py-1 text-xs dark:border-slate-600 dark:bg-slate-900";

function GroupEditor({ group, members, onClose, onSaved }: { group: RoutingGroup | null; members: OrgMember[]; onClose: () => void; onSaved: () => void }) {
  const [name, setName] = useState(group?.name ?? "");
  const [method, setMethod] = useState<"auto" | "manual">(group?.method ?? "auto");
  const [active, setActive] = useState(group?.is_active ?? true);
  const [picked, setPicked] = useState<Record<string, number>>(Object.fromEntries((group?.members ?? []).map((m) => [m.user_id, m.priority])));
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  async function submit() {
    setBusy(true); setErr(null);
    const e = await saveGroup({ id: group?.id, name, method, active, members: Object.entries(picked).map(([user_id, priority]) => ({ user_id, priority })) });
    setBusy(false);
    if (e) { setErr(e); return; }
    onSaved(); onClose();
  }
  return (
    <div className="fixed inset-0 z-[60] flex items-center justify-center bg-slate-900/40 p-4">
      <div className="w-full max-w-md rounded-2xl bg-white p-4 shadow-2xl dark:bg-slate-800">
        <div className="mb-3 flex items-center justify-between">
          <h3 className="text-sm font-bold text-slate-800 dark:text-slate-100">{group ? "Edit group" : "New group"}</h3>
          <button onClick={onClose} aria-label="Close" className="text-slate-400 hover:text-slate-600"><X className="h-4 w-4" /></button>
        </div>
        <input value={name} maxLength={40} onChange={(e) => setName(e.target.value)} placeholder="Group name, e.g. Front line" className={`${sel} mb-2 w-full`} />
        <div className="mb-2 flex flex-wrap items-center gap-3 text-xs text-slate-600 dark:text-slate-300">
          <select value={method} onChange={(e) => setMethod(e.target.value as "auto" | "manual")} className={sel}>
            <option value="auto">Automatic: spread evenly</option><option value="manual">Manual: members claim cases</option>
          </select>
          <label className="flex items-center gap-1.5"><input type="checkbox" checked={active} onChange={(e) => setActive(e.target.checked)} />Active</label>
        </div>
        <p className="mb-1 text-[11px] text-slate-500">Members. Higher priority is chosen first when two advisers have the same number of open cases.</p>
        <div className="max-h-56 space-y-1 overflow-y-auto">
          {members.map((m) => {
            const on = m.user_id in picked;
            return (
              <div key={m.user_id} className="flex items-center gap-2 text-xs">
                <input type="checkbox" checked={on} onChange={(e) => { const n = { ...picked }; if (e.target.checked) n[m.user_id] = 5; else delete n[m.user_id]; setPicked(n); }} />
                <span className="min-w-0 flex-1 truncate text-slate-700 dark:text-slate-200">{m.full_name ?? m.email}</span>
                <span className="text-[10px] text-slate-400">{m.role_name}</span>
                {on && <select value={picked[m.user_id]} onChange={(e) => setPicked({ ...picked, [m.user_id]: Number(e.target.value) })} className={sel}>{Array.from({ length: 10 }, (_, i) => i + 1).map((n) => <option key={n} value={n}>{n}</option>)}</select>}
              </div>
            );
          })}
        </div>
        {err && <p className="mt-2 text-[11px] text-rose-600">{err}</p>}
        <div className="mt-3 flex justify-end gap-2">
          <button onClick={onClose} className="btn px-3 py-1.5 text-xs">Cancel</button>
          <button onClick={submit} disabled={busy || name.trim().length < 2} className="btn btn-primary bg-emerald-600 px-3 py-1.5 text-xs hover:bg-emerald-700">Save</button>
        </div>
      </div>
    </div>
  );
}

export function RoutingPanel({ onClose, onChanged }: { onClose: () => void; onChanged: () => void }) {
  const r = useRouting();
  const [members, setMembers] = useState<OrgMember[]>([]);
  const [editing, setEditing] = useState<RoutingGroup | "new" | null>(null);
  const [accepting, setAccepting] = useState(true);
  const [max, setMax] = useState(25);
  const [useHours, setUseHours] = useState(false);
  const [start, setStart] = useState("09:00");
  const [end, setEnd] = useState("17:30");
  const [days, setDays] = useState<number[]>([1, 2, 3, 4, 5]);
  const [msg, setMsg] = useState<string | null>(null);

  useEffect(() => { if (r.canManage) void loadOrgMembers().then(setMembers); }, [r.canManage]);
  useEffect(() => {
    if (!r.me) return;
    setAccepting(r.me.accepting); setMax(r.me.max_open); setDays(r.me.work_days);
    setUseHours(!!r.me.hours_start); if (r.me.hours_start) { setStart(r.me.hours_start.slice(0, 5)); setEnd((r.me.hours_end ?? "17:30").slice(0, 5)); }
  }, [r.me]);

  async function saveMine() {
    setMsg(null);
    const e = await setAvailability({ accepting, max, start: useHours ? start : null, end: useHours ? end : null, days });
    setMsg(e ?? "Saved."); if (!e) { await r.reload(); onChanged(); }
  }
  async function claim(id: string) {
    setMsg(null); const e = await claimCase(id);
    if (e) setMsg(e); else { await r.reload(); onChanged(); }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40 p-4">
      <div className="max-h-[90vh] w-full max-w-2xl overflow-y-auto rounded-2xl bg-white p-4 shadow-2xl dark:bg-slate-800">
        <div className="mb-3 flex items-center justify-between">
          <h3 className="flex items-center gap-2 text-sm font-bold text-slate-800 dark:text-slate-100"><Users className="h-4 w-4" />Routing</h3>
          <button onClick={onClose} aria-label="Close" className="text-slate-400 hover:text-slate-600"><X className="h-4 w-4" /></button>
        </div>
        {r.error && <p className="mb-2 text-[11px] text-rose-600">{r.error}</p>}

        <section className="mb-4 rounded-xl border border-slate-200 p-3 dark:border-slate-700">
          <div className="mb-2 flex items-center justify-between">
            <h4 className="text-xs font-bold text-slate-700 dark:text-slate-200">My availability</h4>
            {r.me && <span className={`rounded-full px-2 py-0.5 text-[10px] font-bold ${r.me.can_take_now ? "bg-emerald-100 text-emerald-700" : "bg-slate-200 text-slate-600"}`}>{r.me.can_take_now ? "Taking cases now" : "Not taking cases now"}</span>}
          </div>
          <div className="flex flex-wrap items-center gap-3 text-xs text-slate-600 dark:text-slate-300">
            <label className="flex items-center gap-1.5"><input type="checkbox" checked={accepting} onChange={(e) => setAccepting(e.target.checked)} />Accepting new cases</label>
            <label className="flex items-center gap-1.5">Open-case limit
              <input type="number" min={1} max={500} value={max} onChange={(e) => setMax(Math.max(1, Math.min(500, Math.floor(Number(e.target.value) || 1))))} className={`${sel} w-16`} /></label>
            <label className="flex items-center gap-1.5"><input type="checkbox" checked={useHours} onChange={(e) => setUseHours(e.target.checked)} />Working hours (UK time)</label>
            {useHours && (<>
              <input type="time" value={start} onChange={(e) => setStart(e.target.value)} className={sel} /> to <input type="time" value={end} onChange={(e) => setEnd(e.target.value)} className={sel} />
              <div className="flex gap-1">{DAYS.map(([n, l]) => (
                <button key={n} onClick={() => setDays(days.includes(n) ? days.filter((d) => d !== n) : [...days, n].sort())}
                  className={`rounded px-1.5 py-0.5 text-[10px] font-semibold ${days.includes(n) ? "bg-emerald-600 text-white" : "bg-slate-100 text-slate-500 dark:bg-slate-700"}`}>{l}</button>))}</div>
            </>)}
            <button onClick={saveMine} className="btn btn-primary bg-emerald-600 px-3 py-1 text-xs hover:bg-emerald-700">Save</button>
          </div>
        </section>

        <section className="mb-4">
          <div className="mb-2 flex items-center justify-between">
            <h4 className="text-xs font-bold text-slate-700 dark:text-slate-200">Groups</h4>
            {r.canManage && <button onClick={() => setEditing("new")} className="flex items-center gap-1 text-[11px] font-semibold text-emerald-600"><Plus className="h-3 w-3" />New group</button>}
          </div>
          {r.groups.length === 0 && <p className="text-[11px] text-slate-400">No groups yet.</p>}
          <div className="space-y-2">
            {r.groups.map((g) => (
              <div key={g.id} className="rounded-xl border border-slate-200 p-2.5 dark:border-slate-700">
                <div className="flex items-center gap-2 text-xs">
                  <span className="font-semibold text-slate-800 dark:text-slate-100">{g.name}</span>
                  <span className="rounded-full bg-slate-100 px-2 py-0.5 text-[10px] text-slate-600 dark:bg-slate-700 dark:text-slate-300">{g.method === "auto" ? "Automatic" : "Manual"}</span>
                  {!g.is_active && <span className="text-[10px] text-slate-400">switched off</span>}
                  {g.is_member && <span className="text-[10px] text-emerald-600">you are a member</span>}
                  <span className="ml-auto text-[10px] text-slate-500">{g.queued} waiting</span>
                  {r.canManage && <button onClick={() => setEditing(g)} aria-label={`Edit ${g.name}`} className="text-slate-400 hover:text-slate-600"><Pencil className="h-3 w-3" /></button>}
                </div>
                <div className="mt-1.5 flex flex-wrap gap-1.5">
                  {g.members.map((m) => (
                    <span key={m.user_id} className="flex items-center gap-1 rounded-full bg-slate-100 px-2 py-0.5 text-[10px] text-slate-600 dark:bg-slate-700 dark:text-slate-300">
                      <span className={`h-1.5 w-1.5 rounded-full ${m.available ? "bg-emerald-500" : "bg-slate-400"}`} />{m.name ?? "Member"}
                    </span>
                  ))}
                </div>
              </div>
            ))}
          </div>
        </section>

        <section>
          <h4 className="mb-2 flex items-center gap-1.5 text-xs font-bold text-slate-700 dark:text-slate-200"><Inbox className="h-3.5 w-3.5" />Waiting for someone ({r.queue.length})</h4>
          {r.queue.length === 0 && <p className="text-[11px] text-slate-400">Nothing is waiting.</p>}
          <div className="space-y-1">
            {r.queue.map((q) => (
              <div key={q.case_id} className="flex items-center gap-2 rounded-lg bg-slate-50 px-2.5 py-1.5 text-xs dark:bg-slate-900">
                <span className="font-medium text-slate-700 dark:text-slate-200">{q.case_number}</span>
                <span className="text-slate-400">in {q.group}</span>
                <span className="text-[10px] text-slate-400">{relativeTime(q.queued_at)}</span>
                {r.groups.find((g) => g.id === q.group_id)?.is_member && (
                  <button onClick={() => claim(q.case_id)} className="ml-auto rounded bg-emerald-600 px-2 py-0.5 text-[11px] font-semibold text-white hover:bg-emerald-700">Take it</button>
                )}
              </div>
            ))}
          </div>
        </section>
        {msg && <p className="mt-3 text-[11px] text-slate-600 dark:text-slate-300">{msg}</p>}
      </div>
      {editing && <GroupEditor group={editing === "new" ? null : editing} members={members} onClose={() => setEditing(null)} onSaved={() => { void r.reload(); onChanged(); }} />}
    </div>
  );
}
