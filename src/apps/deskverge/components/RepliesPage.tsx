import { useState } from "react";
import { MessageSquareText, Plus } from "lucide-react";
import { EmptyState } from "@/core/ui";
import { supabase } from "@/core/supabase";
import { PRIORITY_LABEL, saveReply, setReplyActions, useDeskOverview, useDeskReplies, type DeskReply, type Priority } from "../lib/desk-hooks";

export function RepliesPage({ canEdit, canManage }: { canEdit: boolean; canManage: boolean }) {
  const { replies, reload } = useDeskReplies();
  const { data: ov } = useDeskOverview();
  const [d, setD] = useState<{ id?: string; title: string; body: string; shared: boolean; status: string; priority: string; tags: string } | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const edit = (r: DeskReply) => setD({ id: r.id, title: r.title, body: r.body, shared: r.shared, status: r.actions?.status_key ?? "", priority: r.actions?.priority ?? "", tags: (r.actions?.add_tags ?? []).join(", ") });
  const save = async (active = true) => {
    if (!d) return;
    const r = await saveReply({ id: d.id, title: d.title, body: d.body, shared: d.shared, active });
    if (r) { setErr(r); return; }
    // a new reply has no id yet: find it by its title to attach the actions
    const actions: Record<string, unknown> = {};
    if (d.status) actions.status_key = d.status;
    if (d.priority) actions.priority = d.priority;
    const tags = d.tags.split(",").map((x) => x.trim().toLowerCase()).filter(Boolean);
    if (tags.length) actions.add_tags = tags;
    const { data: list } = await supabase.rpc("desk_reply_list");
    const id = d.id ?? ((list as DeskReply[] | null) ?? []).find((x) => x.title === d.title.trim())?.id;
    if (id && (Object.keys(actions).length > 0 || d.id)) { const e2 = await setReplyActions(id, actions); if (e2) { setErr(e2); return; } }
    setD(null); setErr(null); await reload();
  };
  return (
    <div className="h-full overflow-y-auto p-4 md:p-6">
      <div className="mx-auto max-w-3xl space-y-3">
        <div className="flex items-center gap-2">
          <h2 className="flex-1 text-base font-semibold text-slate-900 dark:text-slate-100">Saved replies</h2>
          {canEdit && <button className="btn-primary" onClick={() => setD({ title: "", body: "", shared: false, status: "", priority: "", tags: "" })}><Plus className="h-4 w-4" />Add reply</button>}
        </div>
        <p className="text-sm text-slate-500">Ready-made answers you can add to a reply in one click. You can use {"{customer_name}"}, {"{first_name}"}, {"{agent_name}"} and {"{ticket_number}"}; they are filled in for you.</p>
        {replies.length === 0 && <div className="panel"><EmptyState icon={<MessageSquareText className="h-5 w-5" />} title="No saved replies yet" description="Add the answers you give most often." /></div>}
        {replies.map((r) => (
          <div key={r.id} className="panel flex items-start gap-3 !p-4">
            <div className="min-w-0 flex-1">
              <p className="text-sm font-medium text-slate-900 dark:text-slate-100">{r.title}<span className="ml-2 text-xs text-slate-400">{r.shared ? "Shared with the team" : "Only you"}</span></p>
              <p className="mt-1 line-clamp-2 whitespace-pre-wrap text-xs text-slate-500">{r.body}</p>
              {r.actions && Object.keys(r.actions).length > 0 && <p className="mt-1 text-xs text-blue-600">Also changes the ticket when used</p>}
            </div>
            {r.can_edit && <button className="btn-secondary !py-1" onClick={() => edit(r)}>Edit</button>}
          </div>
        ))}
        {d && (
          <div className="panel space-y-3 !p-4">
            <div><label className="label" htmlFor="rp-t">Name</label><input id="rp-t" className="input" maxLength={80} value={d.title} onChange={(e) => setD({ ...d, title: e.target.value })} /></div>
            <div><label className="label" htmlFor="rp-b">Reply text</label><textarea id="rp-b" className="input min-h-[140px]" maxLength={4000} value={d.body} onChange={(e) => setD({ ...d, body: e.target.value })} /></div>
            <p className="text-sm font-medium text-slate-700 dark:text-slate-200">Also do this when the reply is sent (optional)</p>
            <div className="grid gap-3 sm:grid-cols-3">
              <div><label className="label" htmlFor="rp-s">Set status</label><select id="rp-s" className="input" value={d.status} onChange={(e) => setD({ ...d, status: e.target.value })}><option value="">Leave as is</option>{(ov?.statuses ?? []).filter((s) => s.is_active).map((s) => <option key={s.key} value={s.key}>{s.label}</option>)}</select></div>
              <div><label className="label" htmlFor="rp-p">Set priority</label><select id="rp-p" className="input" value={d.priority} onChange={(e) => setD({ ...d, priority: e.target.value })}><option value="">Leave as is</option>{(Object.keys(PRIORITY_LABEL) as Priority[]).map((p) => <option key={p} value={p}>{PRIORITY_LABEL[p]}</option>)}</select></div>
              <div><label className="label" htmlFor="rp-t2">Add tags</label><input id="rp-t2" className="input" placeholder="refund, vip" value={d.tags} onChange={(e) => setD({ ...d, tags: e.target.value })} /></div>
            </div>
            {canManage && !d.id && <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={d.shared} onChange={(e) => setD({ ...d, shared: e.target.checked })} />Share with the whole team</label>}
            {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
            <div className="flex gap-2">
              <button className="btn-primary" onClick={() => save(true)}>Save reply</button>
              {d.id && <button className="btn-secondary" onClick={() => save(false)}>Remove</button>}
              <button className="btn-secondary" onClick={() => { setD(null); setErr(null); }}>Cancel</button>
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
