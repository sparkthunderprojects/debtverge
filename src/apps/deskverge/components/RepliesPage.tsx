import { useState } from "react";
import { MessageSquareText, Plus } from "lucide-react";
import { EmptyState } from "@/core/ui";
import { saveReply, useDeskReplies, type DeskReply } from "../lib/desk-hooks";

export function RepliesPage({ canEdit, canManage }: { canEdit: boolean; canManage: boolean }) {
  const { replies, reload } = useDeskReplies();
  const [d, setD] = useState<{ id?: string; title: string; body: string; shared: boolean } | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const edit = (r: DeskReply) => setD({ id: r.id, title: r.title, body: r.body, shared: r.shared });
  const save = async (active = true) => {
    if (!d) return;
    const r = await saveReply({ ...d, active });
    if (r) setErr(r); else { setD(null); setErr(null); await reload(); }
  };
  return (
    <div className="h-full overflow-y-auto p-4 md:p-6">
      <div className="mx-auto max-w-3xl space-y-3">
        <div className="flex items-center gap-2">
          <h2 className="flex-1 text-base font-semibold text-slate-900 dark:text-slate-100">Saved replies</h2>
          {canEdit && <button className="btn-primary" onClick={() => setD({ title: "", body: "", shared: false })}><Plus className="h-4 w-4" />Add reply</button>}
        </div>
        <p className="text-sm text-slate-500">Ready-made answers you can add to a reply in one click. You can use {"{customer_name}"}, {"{first_name}"}, {"{agent_name}"} and {"{ticket_number}"}; they are filled in for you.</p>
        {replies.length === 0 && <div className="panel"><EmptyState icon={<MessageSquareText className="h-5 w-5" />} title="No saved replies yet" description="Add the answers you give most often." /></div>}
        {replies.map((r) => (
          <div key={r.id} className="panel flex items-start gap-3 !p-4">
            <div className="min-w-0 flex-1">
              <p className="text-sm font-medium text-slate-900 dark:text-slate-100">{r.title}<span className="ml-2 text-xs text-slate-400">{r.shared ? "Shared with the team" : "Only you"}</span></p>
              <p className="mt-1 line-clamp-2 whitespace-pre-wrap text-xs text-slate-500">{r.body}</p>
            </div>
            {r.can_edit && <button className="btn-secondary !py-1" onClick={() => edit(r)}>Edit</button>}
          </div>
        ))}
        {d && (
          <div className="panel space-y-3 !p-4">
            <div><label className="label" htmlFor="rp-t">Name</label><input id="rp-t" className="input" maxLength={80} value={d.title} onChange={(e) => setD({ ...d, title: e.target.value })} /></div>
            <div><label className="label" htmlFor="rp-b">Reply text</label><textarea id="rp-b" className="input min-h-[140px]" maxLength={4000} value={d.body} onChange={(e) => setD({ ...d, body: e.target.value })} /></div>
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
