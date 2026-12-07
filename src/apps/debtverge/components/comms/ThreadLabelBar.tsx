import { useState } from "react";
import { Tag, X, Settings2, Plus } from "lucide-react";
import {
  setThreadLabel, saveThreadStatuses, TONE_CLASS, STATUS_TONES,
  type ThreadStatus, type ThreadLabel, type StatusTone,
} from "@/apps/debtverge/lib/thread-label-hooks";

// Status and tags for one thread, shown under the thread header. Managers can edit the firm's status list.

export function ThreadLabelBar({
  threadId, label, statuses, canEditStatuses, onChanged,
}: { threadId: string; label: ThreadLabel | undefined; statuses: ThreadStatus[]; canEditStatuses: boolean; onChanged: () => void }) {
  const [tagInput, setTagInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [manage, setManage] = useState(false);
  const status = label?.status ?? null;
  const tags = label?.tags ?? [];
  const available = statuses.filter((s) => s.is_active || s.key === status);

  async function apply(nextStatus: string | null, nextTags: string[]) {
    setBusy(true); setErr(null);
    const e = await setThreadLabel(threadId, nextStatus, nextTags);
    setBusy(false);
    if (e) { setErr(e); return; }
    onChanged();
  }
  async function addTag() {
    const t = tagInput.trim();
    if (!t) return;
    setTagInput("");
    await apply(status, [...tags, t]);
  }

  return (
    <div className="flex flex-wrap items-center gap-1.5 border-t border-slate-100 px-3 py-1.5 dark:border-slate-700/50">
      <span className="text-[10px] font-semibold uppercase tracking-wide text-slate-400">Status</span>
      <select
        value={status ?? ""}
        disabled={busy}
        onChange={(e) => void apply(e.target.value || null, tags)}
        className="rounded-lg border border-slate-200 bg-white px-1.5 py-0.5 text-[11px] dark:border-slate-600 dark:bg-slate-900"
      >
        <option value="">No status</option>
        {available.map((s) => <option key={s.key} value={s.key}>{s.label}{s.is_active ? "" : " (retired)"}</option>)}
      </select>
      {canEditStatuses && (
        <button title="Edit the firm's statuses" onClick={() => setManage(true)} className="text-slate-400 hover:text-slate-700"><Settings2 className="h-3.5 w-3.5" /></button>
      )}
      <span className="ml-2 flex items-center gap-1 text-[10px] font-semibold uppercase tracking-wide text-slate-400"><Tag className="h-3 w-3" /> Tags</span>
      {tags.map((t) => (
        <span key={t} className="flex items-center gap-1 rounded-full bg-slate-100 px-2 py-0.5 text-[10px] font-medium text-slate-600 dark:bg-slate-700 dark:text-slate-300">
          {t}
          <button disabled={busy} title={`Remove ${t}`} onClick={() => void apply(status, tags.filter((x) => x !== t))}><X className="h-2.5 w-2.5" /></button>
        </span>
      ))}
      <input
        value={tagInput}
        onChange={(e) => setTagInput(e.target.value)}
        onKeyDown={(e) => { if (e.key === "Enter") { e.preventDefault(); void addTag(); } }}
        placeholder="add tag"
        maxLength={30}
        className="w-20 rounded-lg border border-transparent bg-transparent px-1 py-0.5 text-[11px] placeholder:text-slate-400 focus:border-slate-200 focus:outline-none dark:focus:border-slate-600"
      />
      {err && <span className="text-[10px] text-rose-600">{err}</span>}
      {manage && <ManageStatuses statuses={statuses} onClose={() => setManage(false)} onSaved={onChanged} />}
    </div>
  );
}

function ManageStatuses({ statuses, onClose, onSaved }: { statuses: ThreadStatus[]; onClose: () => void; onSaved: () => void }) {
  const [rows, setRows] = useState<{ key?: string; label: string; tone: StatusTone; is_active: boolean }[]>(statuses.map((s) => ({ ...s })));
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  async function save() {
    setBusy(true); setErr(null);
    const e = await saveThreadStatuses(rows.filter((r) => r.label.trim()));
    setBusy(false);
    if (e) { setErr(e); return; }
    onSaved(); onClose();
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40 p-4">
      <div className="w-full max-w-md rounded-2xl bg-white p-4 shadow-2xl dark:bg-slate-800">
        <div className="mb-3 flex items-center justify-between">
          <h3 className="text-sm font-bold text-slate-800 dark:text-slate-100">Thread statuses</h3>
          <button onClick={onClose} className="text-slate-400 hover:text-slate-600"><X className="h-4 w-4" /></button>
        </div>
        <p className="mb-2 text-[11px] text-slate-500">Statuses in use are never deleted. Switch one off to stop it being chosen.</p>
        <div className="max-h-72 space-y-1.5 overflow-y-auto">
          {rows.map((r, i) => (
            <div key={r.key ?? `new-${i}`} className="flex items-center gap-1.5">
              <input value={r.label} maxLength={40} onChange={(e) => setRows(rows.map((x, j) => (j === i ? { ...x, label: e.target.value } : x)))}
                className="min-w-0 flex-1 rounded-lg border border-slate-200 px-2 py-1 text-xs dark:border-slate-600 dark:bg-slate-900" />
              <select value={r.tone} onChange={(e) => setRows(rows.map((x, j) => (j === i ? { ...x, tone: e.target.value as StatusTone } : x)))}
                className={`rounded-lg px-1.5 py-1 text-[11px] ${TONE_CLASS[r.tone]}`}>
                {STATUS_TONES.map((t) => <option key={t} value={t}>{t}</option>)}
              </select>
              <label className="flex items-center gap-1 text-[10px] text-slate-500">
                <input type="checkbox" checked={r.is_active} onChange={(e) => setRows(rows.map((x, j) => (j === i ? { ...x, is_active: e.target.checked } : x)))} /> on
              </label>
            </div>
          ))}
        </div>
        <button onClick={() => setRows([...rows, { label: "", tone: "slate", is_active: true }])} disabled={rows.length >= 20}
          className="mt-2 flex items-center gap-1 text-xs font-medium text-emerald-700 dark:text-emerald-300"><Plus className="h-3 w-3" /> Add status</button>
        {err && <p className="mt-2 rounded-lg bg-rose-50 px-3 py-2 text-xs text-rose-700">{err}</p>}
        <div className="mt-3 flex justify-end gap-2">
          <button onClick={onClose} className="rounded-lg px-3 py-1.5 text-xs text-slate-500 hover:bg-slate-100">Cancel</button>
          <button onClick={() => void save()} disabled={busy} className="btn btn-primary bg-emerald-600 text-xs hover:bg-emerald-700 disabled:opacity-50">{busy ? "Saving…" : "Save statuses"}</button>
        </div>
      </div>
    </div>
  );
}
