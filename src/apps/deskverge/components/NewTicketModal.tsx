import { useState } from "react";
import { X } from "lucide-react";
import { PRIORITY_LABEL, createTicket, useGroups, type Priority } from "../lib/desk-hooks";

export function NewTicketModal({ onClose, onCreated, presetContact }: {
  onClose: () => void; onCreated: (id: string) => void; presetContact?: { name: string; email: string | null };
}) {
  const { groups, people } = useGroups();
  const [f, setF] = useState({
    subject: "", body: "", name: presetContact?.name ?? "", email: presetContact?.email ?? "", phone: "",
    priority: "normal" as Priority, group: "", assignee: "", channel: "phone",
  });
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const set = (k: keyof typeof f, v: string) => setF((p) => ({ ...p, [k]: v }));

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true); setErr(null);
    const r = await createTicket({ ...f, group: f.group || null, assignee: f.assignee || null });
    setBusy(false);
    if (r.error) setErr(r.error); else if (r.id) onCreated(r.id);
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4" role="dialog" aria-modal="true" aria-label="New ticket">
      <form onSubmit={submit} className="panel max-h-[92vh] w-full max-w-xl space-y-3 overflow-y-auto p-5">
        <div className="flex items-center">
          <h3 className="flex-1 text-base font-semibold text-slate-900 dark:text-slate-100">New ticket</h3>
          <button type="button" className="btn-ghost !px-2" onClick={onClose} aria-label="Close"><X className="h-4 w-4" /></button>
        </div>
        <div className="grid gap-3 sm:grid-cols-2">
          <div><label className="label" htmlFor="nt-name">Customer name</label><input id="nt-name" className="input" value={f.name} onChange={(e) => set("name", e.target.value)} /></div>
          <div><label className="label" htmlFor="nt-email">Customer email</label><input id="nt-email" type="email" className="input" value={f.email} onChange={(e) => set("email", e.target.value)} /></div>
          <div><label className="label" htmlFor="nt-phone">Phone</label><input id="nt-phone" className="input" value={f.phone} onChange={(e) => set("phone", e.target.value)} /></div>
          <div>
            <label className="label" htmlFor="nt-ch">How did it come in</label>
            <select id="nt-ch" className="input" value={f.channel} onChange={(e) => set("channel", e.target.value)}>
              <option value="phone">Phone</option><option value="email">Email</option><option value="chat">Chat</option><option value="manual">Other</option>
            </select>
          </div>
        </div>
        <div><label className="label" htmlFor="nt-sub">Subject</label><input id="nt-sub" required className="input" maxLength={200} value={f.subject} onChange={(e) => set("subject", e.target.value)} /></div>
        <div><label className="label" htmlFor="nt-body">What the customer asked</label><textarea id="nt-body" required className="input min-h-[110px]" value={f.body} onChange={(e) => set("body", e.target.value)} /></div>
        <div className="grid gap-3 sm:grid-cols-3">
          <div><label className="label" htmlFor="nt-pri">Priority</label>
            <select id="nt-pri" className="input" value={f.priority} onChange={(e) => set("priority", e.target.value)}>
              {(Object.keys(PRIORITY_LABEL) as Priority[]).map((p) => <option key={p} value={p}>{PRIORITY_LABEL[p]}</option>)}
            </select></div>
          <div><label className="label" htmlFor="nt-team">Team</label>
            <select id="nt-team" className="input" value={f.group} onChange={(e) => set("group", e.target.value)}>
              <option value="">No team</option>{groups.filter((g) => g.is_active).map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
            </select></div>
          <div><label className="label" htmlFor="nt-asg">Assign to</label>
            <select id="nt-asg" className="input" value={f.assignee} onChange={(e) => set("assignee", e.target.value)}>
              <option value="">Unassigned</option>{people.map((p) => <option key={p.user_id} value={p.user_id}>{p.name ?? p.user_id}</option>)}
            </select></div>
        </div>
        {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secondary" onClick={onClose}>Cancel</button>
          <button className="btn-primary" disabled={busy}>Create ticket</button>
        </div>
      </form>
    </div>
  );
}
