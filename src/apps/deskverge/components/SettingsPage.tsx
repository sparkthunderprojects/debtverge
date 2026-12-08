import { useState } from "react";
import { Copy, Plus } from "lucide-react";
import {
  CHANNEL_LABEL, PRIORITY_LABEL, TONE_CLASS, saveField, saveForm, saveGroup, saveBrand, saveMailSettings, saveRule, saveSettings, saveSla, saveStatuses, saveWorkHours, setAgent, setRoundRobin, useAgents, useBrand, useDeskOverview, useDeskSettings, useFields, useForms, useGroupFlags, useGroups, useMailSettings, useRules, useSla, useWorkHours,
  type DeskField, type DeskForm, type DeskGroup, type DeskRule, type DeskStatus, type Priority, type SlaHours, type StatusCategory, type Tone,
} from "../lib/desk-hooks";

type Tab = "teams" | "agents" | "statuses" | "fields" | "rules" | "targets" | "general" | "forms" | "email" | "brand";

export function SettingsPage() {
  const [tab, setTab] = useState<Tab>("teams");
  return (
    <div className="h-full overflow-y-auto p-4 md:p-6">
      <div className="mx-auto max-w-3xl">
        <h2 className="mb-3 text-base font-semibold text-slate-900 dark:text-slate-100">Settings</h2>
        <div className="mb-4 flex flex-wrap gap-1 border-b border-slate-200 dark:border-slate-700" role="tablist">
          {([["teams", "Teams"], ["agents", "Agents"], ["statuses", "Statuses"], ["fields", "Fields"], ["rules", "Automation"], ["targets", "Reply targets"], ["general", "Help centre and replies"], ["forms", "Web forms"], ["email", "Email"], ["brand", "Look and chat"]] as [Tab, string][]).map(([k, l]) => (
            <button key={k} role="tab" aria-selected={tab === k} onClick={() => setTab(k)}
              className={`-mb-px border-b-2 px-4 py-2 text-sm font-medium ${tab === k ? "border-blue-600 text-blue-600" : "border-transparent text-slate-500 hover:text-slate-700"}`}>{l}</button>
          ))}
        </div>
        {tab === "teams" && <Teams />}
        {tab === "agents" && <Agents />}
        {tab === "statuses" && <Statuses />}
        {tab === "fields" && <Fields />}
        {tab === "general" && <General />}
        {tab === "rules" && <Rules />}
        {tab === "targets" && <Targets />}
        {tab === "forms" && <Forms />}
        {tab === "email" && <EmailTab />}
        {tab === "brand" && <BrandTab />}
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

type RuleDraft = { id?: string; name: string; active: boolean; channel: string; priority: string; email_domain: string; subject_contains: string; text_contains: string;
  set_priority: string; set_group: string; assign_to: string; set_status: string; add_tags: string };
const blankRule: RuleDraft = { name: "", active: true, channel: "", priority: "", email_domain: "", subject_contains: "", text_contains: "", set_priority: "", set_group: "", assign_to: "", set_status: "", add_tags: "" };

function describeRule(r: DeskRule, groups: DeskGroup[]): string {
  const c = r.conditions; const a = r.actions;
  const when = [c.channel && `it came in by ${CHANNEL_LABEL[c.channel] ?? c.channel}`, c.priority && `priority is ${c.priority}`, c.email_domain && `the customer's email ends @${c.email_domain}`,
    c.subject_contains && `the subject has "${c.subject_contains}"`, c.text_contains && `the subject or message has "${c.text_contains}"`].filter(Boolean).join(" and ");
  const then = [a.set_priority && `set priority to ${a.set_priority}`, a.set_group && `send to ${groups.find((g) => g.id === a.set_group)?.name ?? "a team"}`, a.assign_to && "assign to an agent",
    a.set_status && `set status to ${a.set_status}`, a.add_tags?.length && `add tags ${a.add_tags.join(", ")}`].filter(Boolean).join(", ");
  return `When ${when}: ${then}.`;
}

function Rules() {
  const { rules, error, reload } = useRules();
  const { groups, people } = useGroups();
  const { data } = useDeskOverview();
  const [d, setD] = useState<RuleDraft | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const edit = (r: DeskRule) => setD({ id: r.id, name: r.name, active: r.is_active, channel: r.conditions.channel ?? "", priority: r.conditions.priority ?? "", email_domain: r.conditions.email_domain ?? "",
    subject_contains: r.conditions.subject_contains ?? "", text_contains: r.conditions.text_contains ?? "", set_priority: r.actions.set_priority ?? "", set_group: r.actions.set_group ?? "",
    assign_to: r.actions.assign_to ?? "", set_status: r.actions.set_status ?? "", add_tags: (r.actions.add_tags ?? []).join(", ") });
  const save = async () => {
    if (!d) return;
    const conditions: DeskRule["conditions"] = {}; const actions: DeskRule["actions"] = {};
    if (d.channel) conditions.channel = d.channel; if (d.priority) conditions.priority = d.priority;
    if (d.email_domain.trim()) conditions.email_domain = d.email_domain.trim().replace(/^@/, "");
    if (d.subject_contains.trim()) conditions.subject_contains = d.subject_contains.trim(); if (d.text_contains.trim()) conditions.text_contains = d.text_contains.trim();
    if (d.set_priority) actions.set_priority = d.set_priority; if (d.set_group) actions.set_group = d.set_group; if (d.assign_to) actions.assign_to = d.assign_to; if (d.set_status) actions.set_status = d.set_status;
    const tags = d.add_tags.split(",").map((x) => x.trim()).filter(Boolean); if (tags.length) actions.add_tags = tags;
    const r = await saveRule({ id: d.id, name: d.name, conditions, actions, active: d.active });
    if (r) setErr(r); else { setD(null); setErr(null); await reload(); }
  };
  const set = (k: keyof RuleDraft, v: string | boolean) => d && setD({ ...d, [k]: v });
  return (
    <div className="space-y-3">
      <p className="text-sm text-slate-500">Rules run once when a new ticket arrives. If every condition matches, the actions are applied and a note is added to the ticket. Rules run in the order shown.</p>
      {error && <p className="text-sm text-rose-600">{error}</p>}
      {rules.map((r) => (
        <div key={r.id} className="panel flex items-start gap-3 !p-4">
          <div className="min-w-0 flex-1"><p className="text-sm font-medium text-slate-900 dark:text-slate-100">{r.name}{!r.is_active && <span className="ml-2 text-xs text-slate-400">Switched off</span>}</p>
            <p className="text-xs text-slate-500">{describeRule(r, groups)}</p></div>
          <button className="btn-secondary !py-1" onClick={() => edit(r)}>Edit</button>
        </div>
      ))}
      <button className="btn-primary" onClick={() => setD({ ...blankRule })}><Plus className="h-4 w-4" />Add rule</button>
      {d && (
        <div className="panel space-y-3 !p-4">
          <div><label className="label" htmlFor="r-name">Rule name</label><input id="r-name" className="input" value={d.name} onChange={(e) => set("name", e.target.value)} /></div>
          <p className="text-sm font-medium text-slate-700 dark:text-slate-200">When a new ticket matches all of these</p>
          <div className="grid gap-3 sm:grid-cols-2">
            <div><label className="label" htmlFor="r-ch">Came in by</label><select id="r-ch" className="input" value={d.channel} onChange={(e) => set("channel", e.target.value)}>
              <option value="">Any</option>{Object.entries(CHANNEL_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></div>
            <div><label className="label" htmlFor="r-pr">Priority is</label><select id="r-pr" className="input" value={d.priority} onChange={(e) => set("priority", e.target.value)}>
              <option value="">Any</option>{(Object.keys(PRIORITY_LABEL) as Priority[]).map((p) => <option key={p} value={p}>{PRIORITY_LABEL[p]}</option>)}</select></div>
            <div><label className="label" htmlFor="r-dom">Customer email domain</label><input id="r-dom" className="input" placeholder="example.com" value={d.email_domain} onChange={(e) => set("email_domain", e.target.value)} /></div>
            <div><label className="label" htmlFor="r-sub">Subject contains</label><input id="r-sub" className="input" value={d.subject_contains} onChange={(e) => set("subject_contains", e.target.value)} /></div>
            <div className="sm:col-span-2"><label className="label" htmlFor="r-txt">Subject or message contains</label><input id="r-txt" className="input" value={d.text_contains} onChange={(e) => set("text_contains", e.target.value)} /></div>
          </div>
          <p className="text-sm font-medium text-slate-700 dark:text-slate-200">Then do this</p>
          <div className="grid gap-3 sm:grid-cols-2">
            <div><label className="label" htmlFor="r-sp">Set priority</label><select id="r-sp" className="input" value={d.set_priority} onChange={(e) => set("set_priority", e.target.value)}>
              <option value="">Leave as is</option>{(Object.keys(PRIORITY_LABEL) as Priority[]).map((p) => <option key={p} value={p}>{PRIORITY_LABEL[p]}</option>)}</select></div>
            <div><label className="label" htmlFor="r-sg">Send to team</label><select id="r-sg" className="input" value={d.set_group} onChange={(e) => set("set_group", e.target.value)}>
              <option value="">Leave as is</option>{groups.filter((g) => g.is_active).map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}</select></div>
            <div><label className="label" htmlFor="r-as">Assign to</label><select id="r-as" className="input" value={d.assign_to} onChange={(e) => set("assign_to", e.target.value)}>
              <option value="">Leave as is</option>{people.map((p) => <option key={p.user_id} value={p.user_id}>{p.name ?? p.user_id}</option>)}</select></div>
            <div><label className="label" htmlFor="r-st">Set status</label><select id="r-st" className="input" value={d.set_status} onChange={(e) => set("set_status", e.target.value)}>
              <option value="">Leave as is</option>{(data?.statuses ?? []).filter((s) => s.is_active).map((s) => <option key={s.key} value={s.key}>{s.label}</option>)}</select></div>
            <div className="sm:col-span-2"><label className="label" htmlFor="r-tg">Add tags</label><input id="r-tg" className="input" placeholder="billing, vip" value={d.add_tags} onChange={(e) => set("add_tags", e.target.value)} /></div>
          </div>
          <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={d.active} onChange={(e) => set("active", e.target.checked)} />Rule is on</label>
          {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
          <div className="flex gap-2"><button className="btn-primary" onClick={save}>Save rule</button><button className="btn-secondary" onClick={() => { setD(null); setErr(null); }}>Cancel</button></div>
        </div>
      )}
    </div>
  );
}

function Targets() {
  const { sla, reload } = useSla();
  const [draft, setDraft] = useState<Record<string, string> | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  if (!sla) return null;
  const cur = draft ?? Object.fromEntries(Object.entries(sla).map(([k, v]) => [k, String(v)]));
  const save = async () => {
    setErr(null); setMsg(null);
    const h = Object.fromEntries(Object.entries(cur).map(([k, v]) => [k, Number(v)])) as SlaHours;
    const r = await saveSla(h);
    if (r) setErr(r); else { setMsg("Targets saved."); setDraft(null); await reload(); }
  };
  return (
    <div className="space-y-3">
      <p className="text-sm text-slate-500">How many hours your team has to send the first reply, by priority. Tickets past their target are marked "Reply overdue" in the list and counted in Reports.</p>
      <div className="panel grid gap-3 !p-4 sm:grid-cols-4">
        {(["urgent", "high", "normal", "low"] as Priority[]).map((p) => (
          <div key={p}><label className="label" htmlFor={`sla-${p}`}>{PRIORITY_LABEL[p]} (hours)</label>
            <input id={`sla-${p}`} type="number" min={1} max={720} className="input" value={cur[p]} onChange={(e) => setDraft({ ...cur, [p]: e.target.value })} /></div>
        ))}
      </div>
      {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
      {msg && <p className="text-sm text-emerald-600">{msg}</p>}
      <button className="btn-primary" onClick={save}>Save targets</button>
      <WorkingHours />
    </div>
  );
}

const DAYS: [number, string][] = [[1, "Mon"], [2, "Tue"], [3, "Wed"], [4, "Thu"], [5, "Fri"], [6, "Sat"], [7, "Sun"]];
function WorkingHours() {
  const { hours, reload } = useWorkHours();
  const [draft, setDraft] = useState<typeof hours>(null);
  const [msgText, setMsgText] = useState<string | null>(null);
  if (!hours) return null;
  const h = draft ?? hours;
  const set = (patch: Partial<typeof h>) => setDraft({ ...h, ...patch });
  const save = async () => {
    const r = await saveWorkHours(h);
    setMsgText(r ?? "Working hours saved.");
    if (!r) { setDraft(null); await reload(); }
  };
  return (
    <div className="panel mt-4 space-y-3 !p-4">
      <label className="flex items-center gap-2 text-sm font-medium text-slate-900 dark:text-slate-100">
        <input type="checkbox" checked={h.on} onChange={(e) => set({ on: e.target.checked })} />Only count working hours towards reply targets
      </label>
      <p className="text-xs text-slate-500">A ticket that arrives on Friday evening is then due on Monday, not Saturday.</p>
      {h.on && (
        <div className="space-y-3">
          <div className="flex flex-wrap gap-1" role="group" aria-label="Working days">
            {DAYS.map(([n, l]) => (
              <button key={n} type="button" aria-pressed={h.days.includes(n)} onClick={() => set({ days: h.days.includes(n) ? h.days.filter((d) => d !== n) : [...h.days, n] })}
                className={`rounded-md border px-3 py-1 text-sm ${h.days.includes(n) ? "border-blue-600 bg-blue-50 text-blue-700 dark:bg-blue-900/30 dark:text-blue-200" : "border-slate-200 text-slate-500 dark:border-slate-700"}`}>{l}</button>
            ))}
          </div>
          <div className="grid gap-3 sm:grid-cols-3">
            <div><label className="label" htmlFor="wh-start">Opens</label>
              <select id="wh-start" className="input" value={h.start} onChange={(e) => set({ start: Number(e.target.value) })}>{Array.from({ length: 24 }, (_, i) => <option key={i} value={i}>{String(i).padStart(2, "0")}:00</option>)}</select></div>
            <div><label className="label" htmlFor="wh-end">Closes</label>
              <select id="wh-end" className="input" value={h.end} onChange={(e) => set({ end: Number(e.target.value) })}>{Array.from({ length: 24 }, (_, i) => i + 1).map((i) => <option key={i} value={i}>{String(i).padStart(2, "0")}:00</option>)}</select></div>
            <div><label className="label" htmlFor="wh-tz">Time zone</label>
              <input id="wh-tz" className="input" value={h.tz} onChange={(e) => set({ tz: e.target.value })} /></div>
          </div>
        </div>
      )}
      {msgText && <p className="text-sm text-slate-600" role="status">{msgText}</p>}
      {draft && <button className="btn-primary" onClick={save}>Save working hours</button>}
    </div>
  );
}

function Agents() {
  const { agents, error, reload } = useAgents();
  const { groups } = useGroups();
  const { flags, reload: reloadFlags } = useGroupFlags();
  const [err, setErr] = useState<string | null>(null);
  const set = async (u: string, available: boolean, max: number | null) => { const r = await setAgent(u, available, max); if (r) setErr(r); else { setErr(null); await reload(); } };
  return (
    <div className="space-y-4">
      <p className="text-sm text-slate-500">Mark people as away to stop new tickets going to them. The open ticket limit is the most tickets someone can hold when tickets are shared out automatically.</p>
      {(error || err) && <p className="text-sm text-rose-600" role="alert">{error ?? err}</p>}
      <div className="panel divide-y divide-slate-100 overflow-hidden !p-0 dark:divide-slate-700">
        {agents.map((a) => (
          <div key={a.user_id} className="flex flex-wrap items-center gap-3 px-4 py-3">
            <div className="min-w-0 flex-1"><p className="text-sm font-medium text-slate-900 dark:text-slate-100">{a.name}{a.is_me ? " (you)" : ""}</p><p className="text-xs text-slate-500">{a.open_tickets} open ticket{a.open_tickets === 1 ? "" : "s"}</p></div>
            <label className="flex items-center gap-1 text-xs text-slate-500">Limit
              <input className="input !w-20 !py-1" type="number" min={1} max={500} defaultValue={a.max_open} aria-label={`Open ticket limit for ${a.name}`}
                onBlur={(e) => { const n = Number(e.target.value); if (n !== a.max_open && n >= 1) void set(a.user_id, a.available, n); }} /></label>
            <button className={`chip ${a.available ? "bg-emerald-100 text-emerald-700" : "bg-slate-100 text-slate-500"}`} onClick={() => void set(a.user_id, !a.available, null)}>{a.available ? "Available" : "Away"}</button>
          </div>
        ))}
      </div>
      <div>
        <p className="mb-2 text-sm font-medium text-slate-700 dark:text-slate-200">Share out tickets automatically</p>
        <p className="mb-2 text-xs text-slate-500">When this is on for a team, a new ticket sent to the team goes to the available member with the fewest open tickets.</p>
        <div className="panel divide-y divide-slate-100 overflow-hidden !p-0 dark:divide-slate-700">
          {groups.filter((g) => g.is_active).map((g) => (
            <label key={g.id} className="flex items-center gap-3 px-4 py-3 text-sm"><input type="checkbox" checked={flags[g.id] === true}
              onChange={async (e) => { const r = await setRoundRobin(g.id, e.target.checked); if (r) setErr(r); else await reloadFlags(); }} />{g.name}</label>
          ))}
          {groups.length === 0 && <p className="px-4 py-3 text-sm text-slate-500">Add a team first.</p>}
        </div>
      </div>
    </div>
  );
}

const KIND_LABEL: Record<DeskField["kind"], string> = { text: "Text", number: "Number", date: "Date", select: "Choice from a list", checkbox: "Yes or no" };

function Fields() {
  const { fields, error, reload } = useFields();
  const [d, setD] = useState<{ id?: string; label: string; kind: DeskField["kind"]; options: string; required: boolean; active: boolean } | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const save = async () => {
    if (!d) return;
    const r = await saveField({ id: d.id, label: d.label, kind: d.kind, options: d.options.split("\n").map((x) => x.trim()).filter(Boolean), required: d.required, active: d.active });
    if (r) setErr(r); else { setD(null); setErr(null); await reload(); }
  };
  return (
    <div className="space-y-3">
      <p className="text-sm text-slate-500">Extra details your team records on every ticket, such as an account number or the type of debt. They appear in the ticket sidebar.</p>
      {error && <p className="text-sm text-rose-600">{error}</p>}
      {fields.map((f) => (
        <div key={f.id} className="panel flex items-center gap-3 !p-4">
          <div className="min-w-0 flex-1"><p className="text-sm font-medium text-slate-900 dark:text-slate-100">{f.label}{!f.is_active && <span className="ml-2 text-xs text-slate-400">Hidden</span>}</p>
            <p className="text-xs text-slate-500">{KIND_LABEL[f.kind]}{f.kind === "select" ? `: ${f.options.join(", ")}` : ""}</p></div>
          <button className="btn-secondary !py-1" onClick={() => setD({ id: f.id, label: f.label, kind: f.kind, options: f.options.join("\n"), required: f.required, active: f.is_active })}>Edit</button>
        </div>
      ))}
      <button className="btn-primary" onClick={() => setD({ label: "", kind: "text", options: "", required: false, active: true })}><Plus className="h-4 w-4" />Add field</button>
      {d && (
        <div className="panel space-y-3 !p-4">
          <div><label className="label" htmlFor="f-l">Field name</label><input id="f-l" className="input" maxLength={60} value={d.label} onChange={(e) => setD({ ...d, label: e.target.value })} /></div>
          <div><label className="label" htmlFor="f-k">Type</label>
            <select id="f-k" className="input" disabled={!!d.id} value={d.kind} onChange={(e) => setD({ ...d, kind: e.target.value as DeskField["kind"] })}>
              {(Object.keys(KIND_LABEL) as DeskField["kind"][]).map((k) => <option key={k} value={k}>{KIND_LABEL[k]}</option>)}</select></div>
          {d.kind === "select" && <div><label className="label" htmlFor="f-o">Options, one per line</label><textarea id="f-o" className="input min-h-[90px]" value={d.options} onChange={(e) => setD({ ...d, options: e.target.value })} /></div>}
          <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={d.active} onChange={(e) => setD({ ...d, active: e.target.checked })} />Show on tickets</label>
          {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
          <div className="flex gap-2"><button className="btn-primary" onClick={save}>Save field</button><button className="btn-secondary" onClick={() => { setD(null); setErr(null); }}>Cancel</button></div>
        </div>
      )}
    </div>
  );
}

function General() {
  const { settings, reload } = useDeskSettings();
  const [d, setD] = useState<Record<string, string | boolean | number> | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  if (!settings) return null;
  const cur = { ...settings, ...(d ?? {}) } as typeof settings;
  const set = (k: string, v: string | boolean | number) => setD({ ...(d ?? {}), [k]: v });
  const save = async () => {
    setErr(null); setMsg(null);
    const r = await saveSettings({ brand_name: cur.brand_name, portal_enabled: cur.portal_enabled, portal_intro: cur.portal_intro, auto_reply_enabled: cur.auto_reply_enabled, auto_reply_text: cur.auto_reply_text,
      auto_close_days: Number(cur.auto_close_days), csat_enabled: cur.csat_enabled, escalate_overdue: cur.escalate_overdue });
    if (r) setErr(r); else { setMsg("Settings saved."); setD(null); await reload(); }
  };
  const link = cur.portal_enabled && settings.portal_key ? `${window.location.origin}/help-centre/${settings.portal_key}` : null;
  return (
    <div className="space-y-4">
      <div className="panel space-y-3 !p-4">
        <p className="text-sm font-medium text-slate-700 dark:text-slate-200">Help centre</p>
        <div><label className="label" htmlFor="g-b">Name shown to customers</label><input id="g-b" className="input" maxLength={80} value={cur.brand_name} onChange={(e) => set("brand_name", e.target.value)} /></div>
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={cur.portal_enabled} onChange={(e) => set("portal_enabled", e.target.checked)} />Turn on the public help centre and customer ticket links</label>
        <div><label className="label" htmlFor="g-i">Welcome line</label><input id="g-i" className="input" maxLength={500} value={cur.portal_intro} onChange={(e) => set("portal_intro", e.target.value)} /></div>
        {link && <p className="break-all text-xs text-slate-500">Public address: <a className="text-blue-600 hover:underline" href={link} target="_blank" rel="noreferrer">{link}</a></p>}
      </div>
      <div className="panel space-y-3 !p-4">
        <p className="text-sm font-medium text-slate-700 dark:text-slate-200">Automatic replies and clean-up</p>
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={cur.auto_reply_enabled} onChange={(e) => set("auto_reply_enabled", e.target.checked)} />Add an acknowledgement to every new ticket</label>
        <div><label className="label" htmlFor="g-a">Acknowledgement text</label><textarea id="g-a" className="input min-h-[80px]" maxLength={2000} value={cur.auto_reply_text} onChange={(e) => set("auto_reply_text", e.target.value)} />
          <p className="mt-1 text-xs text-slate-400">You can use {"{first_name}"}, {"{customer_name}"} and {"{ticket_number}"}.</p></div>
        <div><label className="label" htmlFor="g-c">Close solved tickets after this many days (0 to keep them solved)</label><input id="g-c" type="number" min={0} max={365} className="input !w-28" value={cur.auto_close_days} onChange={(e) => set("auto_close_days", e.target.value)} /></div>
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={cur.escalate_overdue} onChange={(e) => set("escalate_overdue", e.target.checked)} />Raise the priority one step when a first reply is overdue</label>
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={cur.csat_enabled} onChange={(e) => set("csat_enabled", e.target.checked)} />Let customers rate solved tickets</label>
      </div>
      {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
      {msg && <p className="text-sm text-emerald-600">{msg}</p>}
      <button className="btn-primary" onClick={save}>Save settings</button>
    </div>
  );
}

function EmailTab() {
  const { settings, reload } = useMailSettings();
  const [slug, setSlug] = useState<string | null>(null);
  const [fromName, setFromName] = useState<string | null>(null);
  const [sig, setSig] = useState<string | null>(null);
  const [msgText, setMsgText] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);
  if (!settings) return <p className="text-sm text-slate-500">Loading…</p>;
  const save = async (patch: Record<string, string | boolean | null>) => {
    const r = await saveMailSettings(patch);
    setMsgText(r ?? "Saved");
    if (!r) { setSlug(null); setFromName(null); setSig(null); await reload(); }
  };
  const curSlug = slug ?? settings.inbox_slug;
  const domain = settings.address.includes("@") ? settings.address.split("@")[1] : "desk.debtverge.com";
  return (
    <div className="space-y-4">
      <p className="text-sm text-slate-500">Customers who email your inbox address get a ticket, and your replies go back to them by email. Replies to those emails land on the same ticket.</p>
      <div className="panel space-y-3 !p-4">
        <p className="text-sm font-medium text-slate-900 dark:text-slate-100">Your inbox address</p>
        <div className="flex items-center gap-2">
          <input className="input flex-1" value={curSlug} onChange={(e) => setSlug(e.target.value.toLowerCase())} aria-label="Inbox name" />
          <span className="text-sm text-slate-500">@{domain}</span>
          <button className="btn-secondary !py-1" onClick={() => { void navigator.clipboard.writeText(settings.address); setCopied(true); setTimeout(() => setCopied(false), 1500); }}><Copy className="h-4 w-4" />{copied ? "Copied" : "Copy"}</button>
        </div>
        <p className="text-xs text-slate-500">3 to 31 letters, numbers or dashes. Current address: {settings.address}</p>
        {slug !== null && slug !== settings.inbox_slug && <button className="btn-primary" onClick={() => void save({ inbox_slug: slug })}>Save address</button>}
      </div>
      <div className="panel space-y-3 !p-4">
        <label className="flex items-center gap-2 text-sm text-slate-900 dark:text-slate-100">
          <input type="checkbox" checked={settings.mail_enabled} onChange={(e) => void save({ mail_enabled: e.target.checked })} />
          Email my replies to customers
        </label>
        <div>
          <label className="mb-1 block text-xs text-slate-500">Sender name</label>
          <input className="input w-full" placeholder="Your firm name" value={fromName ?? settings.mail_from_name ?? ""} onChange={(e) => setFromName(e.target.value)} />
        </div>
        <div>
          <label className="mb-1 block text-xs text-slate-500">Signature added to every reply</label>
          <textarea className="input w-full" rows={3} value={sig ?? settings.signature ?? ""} onChange={(e) => setSig(e.target.value)} />
        </div>
        {(fromName !== null || sig !== null) && (
          <button className="btn-primary" onClick={() => void save({ mail_from_name: fromName ?? settings.mail_from_name ?? "", signature: sig ?? settings.signature ?? "" })}>Save</button>
        )}
      </div>
      <p className="text-xs text-slate-500">Waiting to send: {settings.queued}. Failed: {settings.failed}.</p>
      {msgText && <p className="text-sm text-slate-600" role="status">{msgText}</p>}
    </div>
  );
}

function BrandTab() {
  const { brand, reload } = useBrand();
  const [color, setColor] = useState<string | null>(null);
  const [welcome, setWelcome] = useState<string | null>(null);
  const [css, setCss] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);
  if (!brand) return <p className="text-sm text-slate-500">Loading…</p>;
  const save = async (patch: Record<string, string | boolean>) => {
    const r = await saveBrand(patch);
    setNote(r ?? "Saved");
    if (!r) { setColor(null); setWelcome(null); setCss(null); await reload(); }
  };
  const cur = color ?? brand.brand_color;
  const snippet = brand.portal_key ? `<script src="https://app.debtverge.com/deskverge-chat.js" data-key="${brand.portal_key}" async></script>` : "";
  return (
    <div className="space-y-4">
      <div className="panel space-y-3 !p-4">
        <p className="text-sm font-medium text-slate-900 dark:text-slate-100">Brand colour</p>
        <p className="text-xs text-slate-500">Used on your help centre, customer ticket page, chat window and the emails your customers receive.</p>
        <div className="flex items-center gap-3">
          <input type="color" value={cur} onChange={(e) => setColor(e.target.value)} aria-label="Brand colour" className="h-10 w-14 cursor-pointer rounded border border-slate-200" />
          <input className="input !w-32" value={cur} onChange={(e) => setColor(e.target.value)} aria-label="Colour code" />
          <span className="rounded-md px-3 py-1.5 text-sm font-medium text-white" style={{ background: cur }}>Preview</span>
          {color !== null && color !== brand.brand_color && <button className="btn-primary" onClick={() => void save({ brand_color: color })}>Save colour</button>}
        </div>
      </div>
      <div className="panel space-y-3 !p-4">
        <label className="flex items-center gap-2 text-sm font-medium text-slate-900 dark:text-slate-100">
          <input type="checkbox" checked={brand.chat_enabled} onChange={(e) => void save({ chat_enabled: e.target.checked })} />Live chat on your website
        </label>
        <p className="text-xs text-slate-500">Visitors start a chat from a button on your site. Each chat becomes a ticket, and your replies appear in the chat within a few seconds.</p>
        <div>
          <label className="mb-1 block text-xs text-slate-500">Welcome message</label>
          <textarea className="input w-full" rows={2} maxLength={200} value={welcome ?? brand.chat_welcome} onChange={(e) => setWelcome(e.target.value)} />
          {welcome !== null && welcome !== brand.chat_welcome && <button className="btn-primary mt-2" onClick={() => void save({ chat_welcome: welcome })}>Save message</button>}
        </div>
        {brand.chat_enabled && snippet && (
          <div>
            <p className="mb-1 text-xs text-slate-500">Paste this just before the closing body tag on your website.</p>
            <code className="block break-all rounded-md bg-slate-100 p-2 text-xs text-slate-800 dark:bg-slate-800 dark:text-slate-200">{snippet}</code>
            <button className="btn-secondary mt-2 !py-1" onClick={() => { void navigator.clipboard.writeText(snippet); setCopied(true); setTimeout(() => setCopied(false), 1500); }}><Copy className="h-4 w-4" />{copied ? "Copied" : "Copy code"}</button>
          </div>
        )}
      </div>
      <div className="panel space-y-3 !p-4">
        <p className="text-sm font-medium text-slate-900 dark:text-slate-100">Custom styles</p>
        <p className="text-xs text-slate-500">Optional CSS for your help centre and customer ticket page, for example fonts or spacing. Images, imports and scripts are removed. Up to 4,000 characters.</p>
        <textarea className="input w-full font-mono text-xs" rows={6} maxLength={4000} spellCheck={false} placeholder={"h1 { letter-spacing: -0.01em; }"} value={css ?? brand.custom_css ?? ""} onChange={(e) => setCss(e.target.value)} aria-label="Custom CSS" />
        {css !== null && css !== (brand.custom_css ?? "") && <button className="btn-primary" onClick={() => void save({ custom_css: css })}>Save styles</button>}
      </div>
      {note && <p className="text-sm text-slate-600" role="status">{note}</p>}
    </div>
  );
}
