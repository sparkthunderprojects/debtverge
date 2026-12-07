import { useMemo, useState } from "react";
import { Bookmark, Pin, Plus, Pencil, X, Trash2, Users } from "lucide-react";
import { archiveView, saveView, viewMatches, type SavedView, type ViewRule } from "@/apps/debtverge/lib/view-hooks";
import type { ThreadStatus, ThreadLabel } from "@/apps/debtverge/lib/thread-label-hooks";
import type { QueueItem } from "@/apps/debtverge/components/comms/comms-shared";

// Saved views: named filters over the inbox with live counts. Pinned views show first.

const FIELDS: { id: ViewRule["field"]; label: string }[] = [
  { id: "status", label: "Status" }, { id: "channel", label: "Channel" }, { id: "tag", label: "Tag" },
  { id: "assignee", label: "Assigned to" }, { id: "hours_since_update", label: "Hours since last message" },
  { id: "vulnerable", label: "Vulnerable client" }, { id: "unread", label: "Has unread" }, { id: "closed", label: "Closed" },
];
const CHANNELS = ["email", "sms", "whatsapp", "internal_note"] as const;

function blankRule(field: ViewRule["field"], statuses: ThreadStatus[], tags: string[]): ViewRule {
  switch (field) {
    case "status": return { field, op: "is", value: statuses.find((s) => s.is_active)?.key ?? "none" };
    case "channel": return { field, op: "is", value: "email" };
    case "tag": return { field, op: "has", value: tags[0] ?? "" };
    case "assignee": return { field, op: "me" };
    case "hours_since_update": return { field, op: "more_than", value: "24" };
    default: return { field, op: "yes" };
  }
}

export function SavedViewsList({
  views, queue, labels, agentId, activeViewId, onSelect, onManage,
}: {
  views: SavedView[]; queue: QueueItem[]; labels: Map<string, ThreadLabel>; agentId: string;
  activeViewId: string | null; onSelect: (id: string | null) => void; onManage: (v: SavedView | "new") => void;
}) {
  const now = Date.now();
  const counts = useMemo(() => new Map(views.map((v) => [v.id, queue.filter((q) => viewMatches(v, q, labels.get(q.threadId), agentId, now)).length])),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [views, queue, labels, agentId]);
  const sorted = [...views].sort((a, b) => Number(b.pinned) - Number(a.pinned) || a.sort_order - b.sort_order || a.name.localeCompare(b.name));
  return (
    <div className="shrink-0 border-t border-slate-200 p-2 dark:border-slate-700">
      <div className="flex items-center justify-between px-2.5 py-1">
        <span className="text-[10px] font-bold uppercase tracking-wide text-slate-400">Views</span>
        <button onClick={() => onManage("new")} className="flex items-center gap-1 text-[10px] font-semibold text-emerald-600 hover:text-emerald-700"><Plus className="h-3 w-3" />New</button>
      </div>
      {sorted.length === 0 && <p className="px-2.5 pb-1 text-[11px] text-slate-400">No saved views yet.</p>}
      <div className="max-h-40 space-y-0.5 overflow-y-auto">
        {sorted.map((v) => {
          const on = activeViewId === v.id;
          return (
            <div key={v.id} className={`group flex items-center gap-1 rounded-lg pr-1 ${on ? "bg-emerald-50 dark:bg-emerald-500/10" : "hover:bg-slate-100 dark:hover:bg-slate-800"}`}>
              <button onClick={() => onSelect(on ? null : v.id)} className="flex min-w-0 flex-1 items-center gap-2 px-2.5 py-1.5 text-left text-xs font-medium text-slate-600 dark:text-slate-300">
                {v.pinned ? <Pin className="h-3.5 w-3.5 shrink-0 text-emerald-600" /> : <Bookmark className="h-3.5 w-3.5 shrink-0 text-slate-400" />}
                <span className="min-w-0 flex-1 truncate">{v.name}</span>
                {v.shared && <Users className="h-3 w-3 shrink-0 text-slate-400" />}
                <span className="rounded-full bg-slate-200 px-1.5 text-[10px] font-bold text-slate-600 dark:bg-slate-700 dark:text-slate-300">{counts.get(v.id) ?? 0}</span>
              </button>
              {v.can_edit && <button onClick={() => onManage(v)} aria-label={`Edit ${v.name}`} className="hidden text-slate-400 hover:text-slate-600 group-hover:block"><Pencil className="h-3 w-3" /></button>}
            </div>
          );
        })}
      </div>
    </div>
  );
}

export function ViewEditor({
  view, statuses, allTags, canShare, onClose, onSaved,
}: { view: SavedView | null; statuses: ThreadStatus[]; allTags: string[]; canShare: boolean; onClose: () => void; onSaved: (id?: string) => void }) {
  const [name, setName] = useState(view?.name ?? "");
  const [match, setMatch] = useState<"all" | "any">(view?.match ?? "all");
  const [rules, setRules] = useState<ViewRule[]>(view?.rules ?? []);
  const [pinned, setPinned] = useState(view?.pinned ?? false);
  const [shared, setShared] = useState(view?.shared ?? false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const sel = "rounded-lg border border-slate-200 bg-white px-1.5 py-1 text-[11px] dark:border-slate-600 dark:bg-slate-900";

  function patch(i: number, r: ViewRule) { setRules(rules.map((x, j) => (j === i ? r : x))); }

  async function submit() {
    setBusy(true); setErr(null);
    const e = await saveView({ id: view?.id, name, match, rules, pinned, shared, sort: view?.sort_order ?? 0 });
    setBusy(false);
    if (e) { setErr(e); return; }
    onSaved(); onClose();
  }
  async function remove() {
    if (!view) return;
    setBusy(true); const e = await archiveView(view.id); setBusy(false);
    if (e) { setErr(e); return; }
    onSaved(); onClose();
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40 p-4">
      <div className="w-full max-w-lg rounded-2xl bg-white p-4 shadow-2xl dark:bg-slate-800">
        <div className="mb-3 flex items-center justify-between">
          <h3 className="text-sm font-bold text-slate-800 dark:text-slate-100">{view ? "Edit view" : "New view"}</h3>
          <button onClick={onClose} aria-label="Close" className="text-slate-400 hover:text-slate-600"><X className="h-4 w-4" /></button>
        </div>
        <input value={name} maxLength={40} onChange={(e) => setName(e.target.value)} placeholder="View name, e.g. Waiting on client over 2 days"
          className="mb-3 w-full rounded-lg border border-slate-200 px-2.5 py-1.5 text-xs dark:border-slate-600 dark:bg-slate-900" />
        <div className="mb-2 flex items-center gap-2 text-xs text-slate-600 dark:text-slate-300">
          Show threads that meet
          <select value={match} onChange={(e) => setMatch(e.target.value as "all" | "any")} className={sel}>
            <option value="all">all</option><option value="any">any</option>
          </select>
          of these conditions
        </div>
        <div className="max-h-64 space-y-1.5 overflow-y-auto">
          {rules.map((r, i) => (
            <div key={i} className="flex flex-wrap items-center gap-1.5">
              <select value={r.field} onChange={(e) => patch(i, blankRule(e.target.value as ViewRule["field"], statuses, allTags))} className={sel}>
                {FIELDS.map((f) => <option key={f.id} value={f.id}>{f.label}</option>)}
              </select>
              {(r.field === "status" || r.field === "channel") && (
                <>
                  <select value={r.op} onChange={(e) => patch(i, { ...r, op: e.target.value as "is" | "is_not" })} className={sel}><option value="is">is</option><option value="is_not">is not</option></select>
                  <select value={r.value} onChange={(e) => patch(i, { ...r, value: e.target.value } as ViewRule)} className={sel}>
                    {r.field === "status"
                      ? [<option key="none" value="none">No status</option>, ...statuses.map((s) => <option key={s.key} value={s.key}>{s.label}</option>)]
                      : CHANNELS.map((c) => <option key={c} value={c}>{c.replace("_", " ")}</option>)}
                  </select>
                </>
              )}
              {r.field === "tag" && (
                <>
                  <select value={r.op} onChange={(e) => patch(i, { ...r, op: e.target.value as "has" | "has_not" })} className={sel}><option value="has">has</option><option value="has_not">does not have</option></select>
                  <input list="dv-view-tags" value={r.value} maxLength={30} onChange={(e) => patch(i, { ...r, value: e.target.value.toLowerCase() })} className={`${sel} w-28`} placeholder="tag" />
                </>
              )}
              {r.field === "assignee" && (
                <select value={r.op} onChange={(e) => patch(i, { field: "assignee", op: e.target.value as "me" | "unassigned" | "assigned" | "not_me" })} className={sel}>
                  <option value="me">me</option><option value="not_me">someone else or nobody</option><option value="assigned">anyone</option><option value="unassigned">nobody</option>
                </select>
              )}
              {r.field === "hours_since_update" && (
                <>
                  <select value={r.op} onChange={(e) => patch(i, { ...r, op: e.target.value as "more_than" | "less_than" })} className={sel}><option value="more_than">more than</option><option value="less_than">less than</option></select>
                  <input type="number" min={0} max={9999} value={r.value} onChange={(e) => patch(i, { ...r, value: String(Math.max(0, Math.min(9999, Math.floor(Number(e.target.value) || 0)))) })} className={`${sel} w-16`} />
                  <span className="text-[11px] text-slate-500">hours</span>
                </>
              )}
              {(r.field === "vulnerable" || r.field === "unread" || r.field === "closed") && (
                <select value={r.op} onChange={(e) => patch(i, { ...r, op: e.target.value as "yes" | "no" })} className={sel}><option value="yes">yes</option><option value="no">no</option></select>
              )}
              <button onClick={() => setRules(rules.filter((_, j) => j !== i))} aria-label="Remove condition" className="text-slate-400 hover:text-rose-600"><Trash2 className="h-3.5 w-3.5" /></button>
            </div>
          ))}
        </div>
        <datalist id="dv-view-tags">{allTags.map((t) => <option key={t} value={t} />)}</datalist>
        {rules.length < 10 && (
          <button onClick={() => setRules([...rules, blankRule("status", statuses, allTags)])} className="mt-2 flex items-center gap-1 text-[11px] font-semibold text-emerald-600 hover:text-emerald-700"><Plus className="h-3 w-3" />Add condition</button>
        )}
        <div className="mt-3 flex flex-wrap items-center gap-4 text-xs text-slate-600 dark:text-slate-300">
          <label className="flex items-center gap-1.5"><input type="checkbox" checked={pinned} onChange={(e) => setPinned(e.target.checked)} />Pin to top</label>
          {(canShare || view?.shared) && (
            <label className="flex items-center gap-1.5"><input type="checkbox" checked={shared} disabled={!!view} onChange={(e) => setShared(e.target.checked)} />Share with the whole firm</label>
          )}
        </div>
        {err && <p className="mt-2 text-[11px] text-rose-600">{err}</p>}
        <div className="mt-3 flex items-center justify-between">
          {view ? <button onClick={remove} disabled={busy} className="text-[11px] font-semibold text-rose-600 hover:text-rose-700">Archive view</button> : <span />}
          <div className="flex gap-2">
            <button onClick={onClose} className="btn px-3 py-1.5 text-xs">Cancel</button>
            <button onClick={submit} disabled={busy || name.trim().length < 2} className="btn btn-primary bg-emerald-600 px-3 py-1.5 text-xs hover:bg-emerald-700">Save</button>
          </div>
        </div>
      </div>
    </div>
  );
}
