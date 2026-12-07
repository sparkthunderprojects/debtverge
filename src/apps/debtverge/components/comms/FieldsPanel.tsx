import { useState } from "react";
import { ChevronDown, SlidersHorizontal, Plus, X } from "lucide-react";
import {
  useCustomFields, useFieldValues, setFieldValue, saveFields, FIELD_TYPES,
  type CustomField, type FieldDraft, type FieldType,
} from "@/apps/debtverge/lib/field-hooks";

/** Firm-defined fields on this conversation and on the client; managers can edit the field list. */
export function FieldsPanel({ threadId, caseId }: { threadId: string; caseId: string }) {
  const { fields, canEdit, error, reload } = useCustomFields();
  const { values, setValues, error: valuesError } = useFieldValues(threadId, caseId);
  const [open, setOpen] = useState(false);
  const [editing, setEditing] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const active = fields.filter((f) => f.is_active);
  if (!canEdit && active.length === 0 && !error) return null;

  async function commit(f: CustomField, value: string) {
    if ((values[f.id] ?? "") === value) return;
    const prev = values[f.id];
    setValues((v) => ({ ...v, [f.id]: value }));
    const err = await setFieldValue(f, threadId, caseId, value);
    if (err) { setMsg(err); setValues((v) => ({ ...v, [f.id]: prev ?? "" })); } else setMsg(null);
  }

  const group = (target: "thread" | "case", title: string) => {
    const list = active.filter((f) => f.target === target);
    if (list.length === 0) return null;
    return (
      <div>
        <p className="mb-1 text-[10px] font-bold uppercase tracking-wide text-slate-400">{title}</p>
        <div className="grid grid-cols-1 gap-2 sm:grid-cols-2">
          {list.map((f) => (
            <label key={f.id} className="block text-xs text-slate-600 dark:text-slate-300">
              <span className="mb-0.5 block font-medium">{f.label}</span>
              <FieldInput field={f} value={values[f.id] ?? ""} onCommit={(v) => void commit(f, v)} />
            </label>
          ))}
        </div>
      </div>
    );
  };

  return (
    <div className="border-t border-slate-100 bg-white px-3 py-1.5 dark:border-slate-700/50 dark:bg-transparent">
      <button onClick={() => setOpen(!open)} className="flex items-center gap-1.5 text-[11px] font-medium text-slate-500 hover:text-slate-700 dark:text-slate-400">
        <SlidersHorizontal className="h-3 w-3" /> Details ({active.length}) <ChevronDown className={`h-3 w-3 transition-transform ${open ? "rotate-180" : ""}`} />
      </button>
      {open && (
        <div className="mt-2 space-y-3 pb-2">
          {(error || valuesError) && <p className="text-xs text-rose-600">Could not load details: {error ?? valuesError}</p>}
          {msg && <p className="text-xs text-rose-600">{msg}</p>}
          {group("thread", "This conversation")}
          {group("case", "This client")}
          {active.length === 0 && <p className="text-xs text-slate-400">No fields yet.</p>}
          {canEdit && !editing && (
            <button onClick={() => setEditing(true)} className="text-xs font-medium text-blue-600 hover:underline">Edit fields</button>
          )}
          {canEdit && editing && <FieldEditor fields={fields} onDone={() => { setEditing(false); void reload(); }} />}
        </div>
      )}
    </div>
  );
}

function FieldInput({ field, value, onCommit }: { field: CustomField; value: string; onCommit: (v: string) => void }) {
  const [draft, setDraft] = useState(value);
  const [seen, setSeen] = useState(value);
  if (seen !== value) { setSeen(value); setDraft(value); }
  const cls = "input text-xs";
  switch (field.field_type) {
    case "checkbox":
      return <input type="checkbox" checked={value === "true"} onChange={(e) => onCommit(e.target.checked ? "true" : "")} />;
    case "dropdown":
      return (
        <select className={cls} value={value} onChange={(e) => onCommit(e.target.value)}>
          <option value="">—</option>
          {field.options.map((o) => <option key={o} value={o}>{o}</option>)}
        </select>
      );
    case "longtext":
      return <textarea className={cls} rows={2} maxLength={1000} value={draft} onChange={(e) => setDraft(e.target.value)} onBlur={() => onCommit(draft.trim())} />;
    default:
      return (
        <input className={cls} type={field.field_type === "number" ? "number" : field.field_type === "date" ? "date" : "text"} maxLength={1000}
          value={draft} onChange={(e) => setDraft(e.target.value)} onBlur={() => onCommit(draft.trim())} />
      );
  }
}

function FieldEditor({ fields, onDone }: { fields: CustomField[]; onDone: () => void }) {
  const [rows, setRows] = useState<FieldDraft[]>(fields.map((f) => ({ key: f.key, target: f.target, label: f.label, field_type: f.field_type, options: f.options, is_active: f.is_active })));
  const [saving, setSaving] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const patch = (i: number, p: Partial<FieldDraft>) => setRows((r) => r.map((x, j) => (j === i ? { ...x, ...p } : x)));

  async function save() {
    setSaving(true); setErr(null);
    // a field removed from the list is switched off by the database, never deleted
    const e = await saveFields(rows.filter((r) => r.is_active));
    setSaving(false);
    if (e) setErr(e); else onDone();
  }

  return (
    <div className="space-y-2 rounded-lg border border-slate-200 p-2 dark:border-slate-700">
      {rows.map((r, i) => r.is_active && (
        <div key={r.key ?? i} className="flex flex-wrap items-center gap-1.5">
          <input className="input w-40 text-xs" value={r.label} maxLength={40} onChange={(e) => patch(i, { label: e.target.value })} placeholder="Field name" />
          <select className="input w-28 text-xs" value={r.target} disabled={!!r.key && fields.some((f) => f.key === r.key)} onChange={(e) => patch(i, { target: e.target.value as "thread" | "case" })}>
            <option value="thread">Conversation</option><option value="case">Client</option>
          </select>
          <select className="input w-28 text-xs" value={r.field_type} onChange={(e) => patch(i, { field_type: e.target.value as FieldType })}>
            {FIELD_TYPES.map((t) => <option key={t.value} value={t.value}>{t.label}</option>)}
          </select>
          {r.field_type === "dropdown" && (
            <input className="input w-48 text-xs" value={r.options.join(", ")} placeholder="Choices, separated by commas"
              onChange={(e) => patch(i, { options: e.target.value.split(",").map((s) => s.trim()).filter(Boolean).slice(0, 20) })} />
          )}
          <button onClick={() => patch(i, { is_active: false })} title="Switch off" className="text-slate-400 hover:text-rose-600"><X className="h-3.5 w-3.5" /></button>
        </div>
      ))}
      {err && <p className="text-xs text-rose-600">{err}</p>}
      <div className="flex items-center gap-2">
        <button onClick={() => setRows((r) => [...r, { target: "thread", label: "", field_type: "text", options: [], is_active: true }])} className="flex items-center gap-1 text-xs font-medium text-blue-600">
          <Plus className="h-3 w-3" /> Add field
        </button>
        <button onClick={() => void save()} disabled={saving} className="btn btn-primary px-2.5 py-1 text-xs disabled:opacity-50">{saving ? "Saving…" : "Save fields"}</button>
        <button onClick={onDone} className="text-xs text-slate-500">Cancel</button>
      </div>
      <p className="text-[10px] text-slate-400">Switching a field off hides it but keeps what was recorded.</p>
    </div>
  );
}
