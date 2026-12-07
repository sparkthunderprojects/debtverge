import { useState } from "react";
import { Copy, Plus } from "lucide-react";
import {
  PRIORITY_LABEL, TONE_CLASS, saveForm, saveGroup, saveStatuses, useForms, useGroups, useDeskOverview,
  type DeskForm, type DeskGroup, type DeskStatus, type Priority, type StatusCategory, type Tone,
} from "../lib/desk-hooks";

type Tab = "teams" | "statuses" | "forms";

export function SettingsPage() {
  const [tab, setTab] = useState<Tab>("teams");
  return (
    <div className="h-full overflow-y-auto p-4 md:p-6">
      <div className="mx-auto max-w-3xl">
        <h2 className="mb-3 text-base font-semibold text-slate-900 dark:text-slate-100">Settings</h2>
        <div className="mb-4 flex gap-1 border-b border-slate-200 dark:border-slate-700" role="tablist">
          {([["teams", "Teams"], ["statuses", "Statuses"], ["forms", "Web forms"]] as [Tab, string][]).map(([k, l]) => (
            <button key={k} role="tab" aria-selected={tab === k} onClick={() => setTab(k)}
              className={`-mb-px border-b-2 px-4 py-2 text-sm font-medium ${tab === k ? "border-blue-600 text-blue-600" : "border-transparent text-slate-500 hover:text-slate-700"}`}>{l}</button>
          ))}
        </div>
        {tab === "teams" && <Teams />}
        {tab === "statuses" && <Statuses />}
        {tab === "forms" && <Forms />}
      </div>
    </div>
  );
}

function Teams() {
  const { groups, people, error, reload } = useGroups();
  const [editing, setEditing] = useState<{ id?: string; name: string; members: string[]; active: boolean } | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const save = async () => {
    if (!editing) return;
    const r = await saveGroup({ id: editing.id, name: editing.name, members: editing.members, active: editing.active });
    if (r) setErr(r); else { setEditing(null); setErr(null); await reload(); }
  };
  const open = (g: DeskGroup) => setEditing({ id: g.id, name: g.name, members: g.members.map((m) => m.user_id), active: g.is_active });
  return (
    <div className="space-y-3">
      <p className="text-sm text-slate-500">Teams group agents so a ticket can be sent to the right people, such as Billing or Complaints.</p>
      {error && <p className="text-sm text-rose-600">{error}</p>}
      {groups.map((g) => (
        <div key={g.id} className="panel flex items-center gap-3 !p-4">
          <div className="min-w-0 flex-1">
            <p className="text-sm font-medium text-slate-900 dark:text-slate-100">{g.name}{!g.is_active && <span className="ml-2 text-xs text-slate-400">Switched off</span>}</p>
            <p className="truncate text-xs text-slate-500">{g.members.length ? g.members.map((m) => m.name).join(", ") : "No members yet"}</p>
          </div>
          <button className="btn-secondary !py-1" onClick={() => open(g)}>Edit</button>
        </div>
      ))}
      <button className="btn-primary" onClick={() => setEditing({ name: "", members: [], active: true })}><Plus className="h-4 w-4" />Add team</button>
      {editing && (
        <div className="panel space-y-3 !p-4">
          <div><label className="label" htmlFor="tm-name">Team name</label><input id="tm-name" className="input" value={editing.name} onChange={(e) => setEditing({ ...editing, name: e.target.value })} /></div>
          <fieldset>
            <legend className="label">Members</legend>
            <div className="grid gap-1 sm:grid-cols-2">
              {people.map((p) => (
                <label key={p.user_id} className="flex items-center gap-2 text-sm text-slate-700 dark:text-slate-200">
                  <input type="checkbox" checked={editing.members.includes(p.user_id)}
                    onChange={(e) => setEditing({ ...editing, members: e.target.checked ? [...editing.members, p.user_id] : editing.members.filter((x) => x !== p.user_id) })} />
                  {p.name ?? p.user_id}
                </label>
              ))}
            </div>
          </fieldset>
          <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={editing.active} onChange={(e) => setEditing({ ...editing, active: e.target.checked })} />Team is in use</label>
          {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
          <div className="flex gap-2"><button className="btn-primary" onClick={save}>Save team</button><button className="btn-secondary" onClick={() => { setEditing(null); setErr(null); }}>Cancel</button></div>
        </div>
      )}
    </div>
  );
}

const TONES: Tone[] = ["slate", "blue", "amber", "rose", "emerald", "violet"];
const CATS: { v: StatusCategory; l: string }[] = [{ v: "open", l: "Needs our action" }, { v: "waiting", l: "Waiting" }, { v: "solved", l: "Finished" }];

function Statuses() {
  const { data, reload } = useDeskOverview();
  const [list, setList] = useState<DeskStatus[] | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const cur = list ?? data?.statuses ?? [];
  const edit = (i: number, p: Partial<DeskStatus>) => setList(cur.map((s, j) => (j === i ? { ...s, ...p } : s)));
  const add = () => {
    let n = cur.length + 1; let key = `status_${n}`;
    while (cur.some((s) => s.key === key)) key = `status_${++n}`;
    setList([...cur, { key, label: "New status", tone: "slate", category: "open", is_active: true }]);
  };
  const save = async () => {
    setErr(null); setMsg(null);
    const r = await saveStatuses(cur);
    if (r) setErr(r); else { setMsg("Statuses saved."); setList(null); await reload(); }
  };
  return (
    <div className="space-y-3">
      <p className="text-sm text-slate-500">Rename statuses or add your own. Each one belongs to a group, which decides where its tickets are counted. A status in use cannot be removed, only switched off.</p>
      {cur.map((s, i) => (
        <div key={s.key} className="panel flex flex-wrap items-center gap-2 !p-3">
          <input className="input !w-48" value={s.label} onChange={(e) => edit(i, { label: e.target.value })} aria-label="Status name" />
          <select className="input !w-auto" value={s.category} onChange={(e) => edit(i, { category: e.target.value as StatusCategory })} aria-label="Group">
            {CATS.map((c) => <option key={c.v} value={c.v}>{c.l}</option>)}
          </select>
          <select className={`input !w-auto ${TONE_CLASS[s.tone]}`} value={s.tone} onChange={(e) => edit(i, { tone: e.target.value as Tone })} aria-label="Colour">
            {TONES.map((t) => <option key={t} value={t}>{t}</option>)}
          </select>
          <label className="ml-auto flex items-center gap-2 text-sm"><input type="checkbox" checked={s.is_active} onChange={(e) => edit(i, { is_active: e.target.checked })} />In use</label>
        </div>
      ))}
      {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
      {msg && <p className="text-sm text-emerald-600">{msg}</p>}
      <div className="flex gap-2"><button className="btn-secondary" onClick={add}><Plus className="h-4 w-4" />Add status</button><button className="btn-primary" onClick={save}>Save statuses</button></div>
    </div>
  );
}

function Forms() {
  const { forms, error, reload } = useForms();
  const { groups } = useGroups();
  const [editing, setEditing] = useState<{ id?: string; name: string; group: string; priority: Priority; success: string; active: boolean } | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [copied, setCopied] = useState<string | null>(null);
  const link = (f: DeskForm) => `${window.location.origin}/help/${f.public_key}`;
  const save = async () => {
    if (!editing) return;
    const r = await saveForm({ id: editing.id, name: editing.name, group: editing.group || null, priority: editing.priority, success: editing.success, active: editing.active });
    if (r) setErr(r); else { setEditing(null); setErr(null); await reload(); }
  };
  return (
    <div className="space-y-3">
      <p className="text-sm text-slate-500">A web form is a public page where customers send a request. Each request becomes a ticket. Share the link or put it on your website.</p>
      {error && <p className="text-sm text-rose-600">{error}</p>}
      {forms.map((f) => (
        <div key={f.id} className="panel space-y-2 !p-4">
          <div className="flex items-center gap-3">
            <p className="flex-1 text-sm font-medium text-slate-900 dark:text-slate-100">{f.name}{!f.is_active && <span className="ml-2 text-xs text-slate-400">Switched off</span>}</p>
            <button className="btn-secondary !py-1" onClick={() => setEditing({ id: f.id, name: f.name, group: f.group_id ?? "", priority: f.priority, success: f.success_message, active: f.is_active })}>Edit</button>
          </div>
          <div className="flex items-center gap-2">
            <input readOnly className="input !py-1.5 text-xs" value={link(f)} aria-label="Form link" onFocus={(e) => e.currentTarget.select()} />
            <button className="btn-secondary !py-1.5" onClick={async () => { await navigator.clipboard?.writeText(link(f)); setCopied(f.id); setTimeout(() => setCopied(null), 1500); }}>
              <Copy className="h-4 w-4" />{copied === f.id ? "Copied" : "Copy"}
            </button>
          </div>
        </div>
      ))}
      <button className="btn-primary" onClick={() => setEditing({ name: "", group: "", priority: "normal", success: "", active: true })}><Plus className="h-4 w-4" />Add web form</button>
      {editing && (
        <div className="panel space-y-3 !p-4">
          <div><label className="label" htmlFor="wf-name">Form name</label><input id="wf-name" className="input" value={editing.name} onChange={(e) => setEditing({ ...editing, name: e.target.value })} /></div>
          <div className="grid gap-3 sm:grid-cols-2">
            <div><label className="label" htmlFor="wf-team">Send tickets to team</label>
              <select id="wf-team" className="input" value={editing.group} onChange={(e) => setEditing({ ...editing, group: e.target.value })}>
                <option value="">No team</option>{groups.filter((g) => g.is_active).map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
              </select></div>
            <div><label className="label" htmlFor="wf-pri">Priority</label>
              <select id="wf-pri" className="input" value={editing.priority} onChange={(e) => setEditing({ ...editing, priority: e.target.value as Priority })}>
                {(Object.keys(PRIORITY_LABEL) as Priority[]).map((p) => <option key={p} value={p}>{PRIORITY_LABEL[p]}</option>)}
              </select></div>
          </div>
          <div><label className="label" htmlFor="wf-ok">Message shown after sending</label><textarea id="wf-ok" className="input" rows={2} maxLength={400} value={editing.success} onChange={(e) => setEditing({ ...editing, success: e.target.value })} placeholder="Thank you. We have your message and will reply by email." /></div>
          <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={editing.active} onChange={(e) => setEditing({ ...editing, active: e.target.checked })} />Form is open</label>
          {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
          <div className="flex gap-2"><button className="btn-primary" onClick={save}>Save form</button><button className="btn-secondary" onClick={() => { setEditing(null); setErr(null); }}>Cancel</button></div>
        </div>
      )}
    </div>
  );
}
