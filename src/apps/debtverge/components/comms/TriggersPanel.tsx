import { useEffect, useState } from "react";
import { X, Zap, Plus, Pencil, Trash2, Play, History } from "lucide-react";
import {
  useTriggers, saveTrigger, runTriggersNow, loadTriggerLog,
  type Trigger, type TriggerRule, type TriggerAction, type TriggerLogEntry,
} from "@/apps/debtverge/lib/trigger-hooks";
import { useThreadLabels } from "@/apps/debtverge/lib/thread-label-hooks";
import { useRouting, loadOrgMembers, type OrgMember } from "@/apps/debtverge/lib/routing-hooks";
import { relativeTime } from "@/core/format";

// Triggers: "if a thread meets these conditions, do these things". Actions stay inside the firm: a trigger never messages a client.

const sel = "rounded-lg border border-slate-200 bg-white px-1.5 py-1 text-[11px] dark:border-slate-600 dark:bg-slate-900";
const FIELDS: { id: TriggerRule["field"]; label: string }[] = [
  { id: "status", label: "Status" }, { id: "channel", label: "Channel" }, { id: "tag", label: "Tag" }, { id: "assignee", label: "Assigned" },
  { id: "hours_since_update", label: "Hours since last message" }, { id: "last_direction", label: "Last message was" },
  { id: "vulnerable", label: "Vulnerable client" }, { id: "unread", label: "Has unread" }, { id: "complaint", label: "Possible complaint" }, { id: "closed", label: "Closed" },
];
const ACTIONS: { id: TriggerAction["type"]; label: string }[] = [
  { id: "set_status", label: "Set status" }, { id: "add_tag", label: "Add tag" }, { id: "remove_tag", label: "Remove tag" },
  { id: "assign", label: "Assign to adviser" }, { id: "route_group", label: "Route to group" }, { id: "add_note", label: "Add private note" },
];

function blankRule(f: TriggerRule["field"], firstStatus: string): TriggerRule {
  switch (f) {
    case "status": return { field: f, op: "is", value: firstStatus };
    case "channel": return { field: f, op: "is", value: "email" };
    case "tag": return { field: f, op: "has", value: "" };
    case "assignee": return { field: f, op: "unassigned" };
    case "hours_since_update": return { field: f, op: "more_than", value: "24" };
    case "last_direction": return { field: f, op: "is", value: "inbound" };
    default: return { field: f, op: "yes" };
  }
}

function describe(t: Trigger): string {
  return `${t.event === "inbound_message" ? "When a client message arrives" : "Every 15 minutes"}: ${t.actions.map((a) => ACTIONS.find((x) => x.id === a.type)?.label.toLowerCase()).join(", ")}`;
}

function TriggerEditor({ trigger, onClose, onSaved }: { trigger: Trigger | null; onClose: () => void; onSaved: () => void }) {
  const labels = useThreadLabels();
  const routing = useRouting();
  const [members, setMembers] = useState<OrgMember[]>([]);
  useEffect(() => { void loadOrgMembers().then(setMembers); }, []);
  const statuses = labels.statuses.filter((s) => s.is_active);
  const [name, setName] = useState(trigger?.name ?? "");
  const [description, setDescription] = useState(trigger?.description ?? "");
  const [event, setEvent] = useState<"inbound_message" | "timed">(trigger?.event ?? "inbound_message");
  const [match, setMatch] = useState<"all" | "any">(trigger?.match ?? "all");
  const [rules, setRules] = useState<TriggerRule[]>(trigger?.rules ?? []);
  const [actions, setActions] = useState<TriggerAction[]>(trigger?.actions ?? []);
  const [active, setActive] = useState(trigger?.is_active ?? true);
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const firstStatus = statuses[0]?.key ?? "none";

  const setRule = (i: number, r: TriggerRule) => setRules(rules.map((x, j) => (j === i ? r : x)));
  const setAction = (i: number, a: TriggerAction) => setActions(actions.map((x, j) => (j === i ? a : x)));
  function blankAction(t: TriggerAction["type"]): TriggerAction {
    if (t === "set_status") return { type: t, value: firstStatus };
    if (t === "assign") return { type: t, value: members[0]?.user_id ?? "" };
    if (t === "route_group") return { type: t, value: routing.groups.find((g) => g.is_active)?.id ?? "" };
    return { type: t, value: "" };
  }
  async function submit() {
    setBusy(true); setErr(null);
    const e = await saveTrigger({ id: trigger?.id, name, description, event, match, rules, actions, active });
    setBusy(false);
    if (e) { setErr(e); return; }
    onSaved(); onClose();
  }

  return (
    <div className="fixed inset-0 z-[60] flex items-center justify-center bg-slate-900/40 p-4">
      <div className="max-h-[90vh] w-full max-w-xl overflow-y-auto rounded-2xl bg-white p-4 shadow-2xl dark:bg-slate-800">
        <div className="mb-3 flex items-center justify-between">
          <h3 className="text-sm font-bold text-slate-800 dark:text-slate-100">{trigger ? "Edit trigger" : "New trigger"}</h3>
          <button onClick={onClose} aria-label="Close" className="text-slate-400 hover:text-slate-600"><X className="h-4 w-4" /></button>
        </div>
        <input value={name} maxLength={60} onChange={(e) => setName(e.target.value)} placeholder="Name, e.g. Escalate complaints" className={`${sel} mb-2 w-full text-xs`} />
        <input value={description} maxLength={200} onChange={(e) => setDescription(e.target.value)} placeholder="Description (optional)" className={`${sel} mb-3 w-full text-xs`} />
        <div className="mb-2 flex flex-wrap items-center gap-2 text-xs text-slate-600 dark:text-slate-300">
          Run
          <select value={event} onChange={(e) => setEvent(e.target.value as "inbound_message" | "timed")} className={sel}>
            <option value="inbound_message">when a client message arrives</option><option value="timed">every 15 minutes on open threads</option>
          </select>
          if
          <select value={match} onChange={(e) => setMatch(e.target.value as "all" | "any")} className={sel}><option value="all">all</option><option value="any">any</option></select>
          of these are true
        </div>
        <div className="space-y-1.5">
          {rules.map((r, i) => (
            <div key={i} className="flex flex-wrap items-center gap-1.5">
              <select value={r.field} onChange={(e) => setRule(i, blankRule(e.target.value as TriggerRule["field"], firstStatus))} className={sel}>{FIELDS.map((f) => <option key={f.id} value={f.id}>{f.label}</option>)}</select>
              {(r.field === "status" || r.field === "channel") && (<>
                <select value={r.op} onChange={(e) => setRule(i, { ...r, op: e.target.value as "is" | "is_not" })} className={sel}><option value="is">is</option><option value="is_not">is not</option></select>
                <select value={r.value} onChange={(e) => setRule(i, { ...r, value: e.target.value })} className={sel}>
                  {r.field === "status" ? [<option key="none" value="none">No status</option>, ...statuses.map((s) => <option key={s.key} value={s.key}>{s.label}</option>)]
                    : ["email", "sms", "whatsapp", "internal_note"].map((c) => <option key={c} value={c}>{c.replace("_", " ")}</option>)}
                </select></>)}
              {r.field === "tag" && (<>
                <select value={r.op} onChange={(e) => setRule(i, { ...r, op: e.target.value as "has" | "has_not" })} className={sel}><option value="has">has</option><option value="has_not">does not have</option></select>
                <input value={r.value} maxLength={30} onChange={(e) => setRule(i, { ...r, value: e.target.value.toLowerCase() })} className={`${sel} w-28`} placeholder="tag" /></>)}
              {r.field === "assignee" && <select value={r.op} onChange={(e) => setRule(i, { field: "assignee", op: e.target.value as "assigned" | "unassigned" })} className={sel}><option value="unassigned">nobody</option><option value="assigned">someone</option></select>}
              {r.field === "hours_since_update" && (<>
                <select value={r.op} onChange={(e) => setRule(i, { ...r, op: e.target.value as "more_than" | "less_than" })} className={sel}><option value="more_than">more than</option><option value="less_than">less than</option></select>
                <input type="number" min={0} max={9999} value={r.value} onChange={(e) => setRule(i, { ...r, value: String(Math.max(0, Math.min(9999, Math.floor(Number(e.target.value) || 0)))) })} className={`${sel} w-16`} /><span className="text-[11px] text-slate-500">hours</span></>)}
              {r.field === "last_direction" && <select value={r.value} onChange={(e) => setRule(i, { field: "last_direction", op: "is", value: e.target.value as "inbound" | "outbound" })} className={sel}><option value="inbound">from the client</option><option value="outbound">from us</option></select>}
              {(r.field === "vulnerable" || r.field === "unread" || r.field === "closed" || r.field === "complaint") && (
                <select value={r.op} onChange={(e) => setRule(i, { ...r, op: e.target.value as "yes" | "no" })} className={sel}><option value="yes">yes</option><option value="no">no</option></select>)}
              <button onClick={() => setRules(rules.filter((_, j) => j !== i))} aria-label="Remove condition" className="text-slate-400 hover:text-rose-600"><Trash2 className="h-3.5 w-3.5" /></button>
            </div>
          ))}
        </div>
        {rules.length < 10 && <button onClick={() => setRules([...rules, blankRule("unread", firstStatus)])} className="mt-2 flex items-center gap-1 text-[11px] font-semibold text-emerald-600"><Plus className="h-3 w-3" />Add condition</button>}

        <p className="mb-1 mt-4 text-xs text-slate-600 dark:text-slate-300">Then do (inside the firm only, nothing is sent to the client):</p>
        <div className="space-y-1.5">
          {actions.map((a, i) => (
            <div key={i} className="flex flex-wrap items-center gap-1.5">
              <select value={a.type} onChange={(e) => setAction(i, blankAction(e.target.value as TriggerAction["type"]))} className={sel}>{ACTIONS.map((x) => <option key={x.id} value={x.id}>{x.label}</option>)}</select>
              {a.type === "set_status" && <select value={a.value} onChange={(e) => setAction(i, { ...a, value: e.target.value })} className={sel}>{statuses.map((s) => <option key={s.key} value={s.key}>{s.label}</option>)}</select>}
              {(a.type === "add_tag" || a.type === "remove_tag") && <input value={a.value} maxLength={30} onChange={(e) => setAction(i, { ...a, value: e.target.value.toLowerCase() })} className={`${sel} w-28`} placeholder="tag" />}
              {a.type === "assign" && <select value={a.value} onChange={(e) => setAction(i, { ...a, value: e.target.value })} className={sel}>{members.map((m) => <option key={m.user_id} value={m.user_id}>{m.full_name ?? m.email}</option>)}</select>}
              {a.type === "route_group" && <select value={a.value} onChange={(e) => setAction(i, { ...a, value: e.target.value })} className={sel}>{routing.groups.filter((g) => g.is_active).map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}</select>}
              {a.type === "add_note" && <input value={a.value} maxLength={500} onChange={(e) => setAction(i, { ...a, value: e.target.value })} className={`${sel} min-w-0 flex-1`} placeholder="Private note text" />}
              <button onClick={() => setActions(actions.filter((_, j) => j !== i))} aria-label="Remove action" className="text-slate-400 hover:text-rose-600"><Trash2 className="h-3.5 w-3.5" /></button>
            </div>
          ))}
        </div>
        {actions.length < 5 && <button onClick={() => setActions([...actions, blankAction("add_tag")])} className="mt-2 flex items-center gap-1 text-[11px] font-semibold text-emerald-600"><Plus className="h-3 w-3" />Add action</button>}

        <label className="mt-3 flex items-center gap-1.5 text-xs text-slate-600 dark:text-slate-300"><input type="checkbox" checked={active} onChange={(e) => setActive(e.target.checked)} />Active</label>
        {err && <p className="mt-2 text-[11px] text-rose-600">{err}</p>}
        <div className="mt-3 flex justify-end gap-2">
          <button onClick={onClose} className="btn px-3 py-1.5 text-xs">Cancel</button>
          <button onClick={submit} disabled={busy || name.trim().length < 2 || rules.length === 0 || actions.length === 0} className="btn btn-primary bg-emerald-600 px-3 py-1.5 text-xs hover:bg-emerald-700">Save</button>
        </div>
      </div>
    </div>
  );
}

export function TriggersPanel({ onClose, onChanged }: { onClose: () => void; onChanged: () => void }) {
  const t = useTriggers();
  const [editing, setEditing] = useState<Trigger | "new" | null>(null);
  const [logFor, setLogFor] = useState<Trigger | null>(null);
  const [log, setLog] = useState<TriggerLogEntry[]>([]);
  const [msg, setMsg] = useState<string | null>(null);

  async function run() {
    setMsg(null); const r = await runTriggersNow();
    setMsg(r.error ?? `Timed triggers acted on ${r.acted} thread${r.acted === 1 ? "" : "s"}.`);
    await t.reload(); onChanged();
  }
  async function openLog(tr: Trigger) { setLogFor(tr); setLog(await loadTriggerLog(tr.id)); }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40 p-4">
      <div className="max-h-[90vh] w-full max-w-2xl overflow-y-auto rounded-2xl bg-white p-4 shadow-2xl dark:bg-slate-800">
        <div className="mb-3 flex items-center justify-between">
          <h3 className="flex items-center gap-2 text-sm font-bold text-slate-800 dark:text-slate-100"><Zap className="h-4 w-4" />Automation triggers</h3>
          <div className="flex items-center gap-3">
            {t.canEdit && <button onClick={run} className="flex items-center gap-1 text-[11px] font-semibold text-slate-600 hover:text-slate-800 dark:text-slate-300"><Play className="h-3 w-3" />Run timed triggers now</button>}
            {t.canEdit && <button onClick={() => setEditing("new")} className="flex items-center gap-1 text-[11px] font-semibold text-emerald-600"><Plus className="h-3 w-3" />New trigger</button>}
            <button onClick={onClose} aria-label="Close" className="text-slate-400 hover:text-slate-600"><X className="h-4 w-4" /></button>
          </div>
        </div>
        {t.error && <p className="mb-2 text-[11px] text-rose-600">{t.error}</p>}
        {t.triggers.length === 0 && <p className="text-[11px] text-slate-400">No triggers yet.</p>}
        <div className="space-y-2">
          {t.triggers.map((tr) => (
            <div key={tr.id} className="rounded-xl border border-slate-200 p-2.5 dark:border-slate-700">
              <div className="flex items-center gap-2 text-xs">
                <span className="font-semibold text-slate-800 dark:text-slate-100">{tr.name}</span>
                <span className={`rounded-full px-2 py-0.5 text-[10px] ${tr.is_active ? "bg-emerald-100 text-emerald-700" : "bg-slate-200 text-slate-500"}`}>{tr.is_active ? "Active" : "Off"}</span>
                <span className="ml-auto text-[10px] text-slate-500">Used {tr.times_used}×{tr.last_run_at ? `, last ${relativeTime(tr.last_run_at)}` : ""}</span>
                {t.canEdit && <button onClick={() => void openLog(tr)} aria-label={`History of ${tr.name}`} className="text-slate-400 hover:text-slate-600"><History className="h-3 w-3" /></button>}
                {t.canEdit && <button onClick={() => setEditing(tr)} aria-label={`Edit ${tr.name}`} className="text-slate-400 hover:text-slate-600"><Pencil className="h-3 w-3" /></button>}
              </div>
              {tr.description && <p className="mt-0.5 text-[11px] text-slate-500">{tr.description}</p>}
              <p className="mt-1 text-[11px] text-slate-500">{describe(tr)}</p>
            </div>
          ))}
        </div>
        {logFor && (
          <div className="mt-3 rounded-xl bg-slate-50 p-2.5 text-[11px] dark:bg-slate-900">
            <div className="mb-1 flex items-center justify-between font-semibold text-slate-700 dark:text-slate-200">History: {logFor.name}<button onClick={() => setLogFor(null)} aria-label="Close history"><X className="h-3 w-3" /></button></div>
            {log.length === 0 ? <p className="text-slate-400">It has not acted yet.</p> : log.map((l, i) => (
              <p key={i} className="text-slate-600 dark:text-slate-300">{relativeTime(l.ran_at)}: {l.case_number} ({l.applied.map((a) => a.type.replace("_", " ")).join(", ") || "no change"})</p>
            ))}
          </div>
        )}
        {msg && <p className="mt-3 text-[11px] text-slate-600 dark:text-slate-300">{msg}</p>}
      </div>
      {editing && <TriggerEditor trigger={editing === "new" ? null : editing} onClose={() => setEditing(null)} onSaved={() => { void t.reload(); onChanged(); }} />}
    </div>
  );
}
