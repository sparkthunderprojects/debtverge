import { useEffect, useState } from "react";
import { MessageSquareText, ChevronDown, Plus, Pencil, Archive, X, Users, User } from "lucide-react";
import {
  useSavedReplies, saveReply, archiveReply, mergeReply, MERGE_FIELDS,
  type SavedReply, type ReplyChannel, type MergeContext,
} from "@/apps/debtverge/lib/reply-hooks";

// Saved replies for the composer: pick one to fill the message (merge fields filled in), or manage the firm's replies.

export function SavedRepliesButton({
  channel, ctx, onPick, openSignal,
}: { channel: ReplyChannel; ctx: MergeContext; onPick: (r: { subject: string | null; body: string }) => void; openSignal?: number }) {
  const [open, setOpen] = useState(false);
  useEffect(() => { if (openSignal) setOpen(true); }, [openSignal]);
  const [managing, setManaging] = useState<SavedReply | "new" | null>(null);
  const { replies, loading, error, reload } = useSavedReplies(channel);

  return (
    <div className="relative">
      <button
        onClick={() => setOpen(!open)}
        className="flex items-center gap-1.5 rounded-lg px-2.5 py-1.5 text-xs font-medium text-slate-500 transition-all hover:bg-slate-100 dark:text-slate-400 dark:hover:bg-slate-700"
      >
        <MessageSquareText className="h-3.5 w-3.5" />
        Saved replies <ChevronDown className="h-3 w-3" />
      </button>
      {open && (
        <>
          <div className="fixed inset-0 z-10" onClick={() => setOpen(false)} />
          <div className="absolute bottom-full left-0 z-20 mb-1 w-72 rounded-xl border border-slate-200 bg-white p-1.5 shadow-xl dark:border-slate-600 dark:bg-slate-800">
            {loading && <p className="px-3 py-2 text-xs text-slate-400">Loading…</p>}
            {error && <p className="px-3 py-2 text-xs text-rose-600">Could not load replies: {error}</p>}
            {!loading && !error && replies.length === 0 && (
              <p className="px-3 py-2 text-xs text-slate-400">No saved {channel === "email" ? "email" : channel === "sms" ? "SMS" : "WhatsApp"} replies yet.</p>
            )}
            <div className="max-h-64 overflow-y-auto">
              {replies.map((r) => (
                <button
                  key={r.id}
                  onClick={() => { onPick({ subject: r.subject ? mergeReply(r.subject, ctx) : null, body: mergeReply(r.body, ctx) }); setOpen(false); }}
                  className="flex w-full items-start gap-2 rounded-lg px-3 py-2 text-left transition-all hover:bg-slate-50 dark:hover:bg-slate-700"
                >
                  {r.shared ? <Users className="mt-0.5 h-3.5 w-3.5 shrink-0 text-slate-400" /> : <User className="mt-0.5 h-3.5 w-3.5 shrink-0 text-slate-400" />}
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-xs font-medium text-slate-700 dark:text-slate-200">{r.title}</span>
                    <span className="block truncate text-[10px] text-slate-400">{r.body}</span>
                  </span>
                </button>
              ))}
            </div>
            <button
              onClick={() => { setOpen(false); setManaging("new"); }}
              className="mt-1 flex w-full items-center gap-2 rounded-lg border-t border-slate-100 px-3 py-2 text-xs font-medium text-emerald-700 hover:bg-emerald-50 dark:border-slate-700 dark:text-emerald-300 dark:hover:bg-slate-700"
            >
              <Plus className="h-3.5 w-3.5" /> Add or manage replies
            </button>
          </div>
        </>
      )}
      {managing && (
        <ManageReplies
          channel={channel}
          start={managing}
          onClose={() => setManaging(null)}
          onChanged={reload}
        />
      )}
    </div>
  );
}

function ManageReplies({
  channel, start, onClose, onChanged,
}: { channel: ReplyChannel; start: SavedReply | "new"; onClose: () => void; onChanged: () => void }) {
  const { replies, reload } = useSavedReplies(undefined);
  const [editing, setEditing] = useState<SavedReply | "new" | null>(start);
  const [title, setTitle] = useState(start === "new" ? "" : start.title);
  const [ch, setCh] = useState<ReplyChannel>(start === "new" ? channel : start.channel);
  const [subject, setSubject] = useState(start === "new" ? "" : start.subject ?? "");
  const [body, setBody] = useState(start === "new" ? "" : start.body);
  const [shared, setShared] = useState(start === "new" ? false : start.shared);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  function begin(r: SavedReply | "new") {
    setEditing(r); setErr(null);
    setTitle(r === "new" ? "" : r.title); setCh(r === "new" ? channel : r.channel);
    setSubject(r === "new" ? "" : r.subject ?? ""); setBody(r === "new" ? "" : r.body); setShared(r === "new" ? false : r.shared);
  }
  async function save() {
    setBusy(true); setErr(null);
    const e = await saveReply({ id: editing && editing !== "new" ? editing.id : null, title, channel: ch, subject, body, shared });
    setBusy(false);
    if (e) { setErr(e); return; }
    setEditing(null); await reload(); onChanged();
  }
  async function archive(r: SavedReply) {
    setBusy(true); setErr(null);
    const e = await archiveReply(r.id);
    setBusy(false);
    if (e) { setErr(e); return; }
    if (editing !== "new" && editing?.id === r.id) setEditing(null);
    await reload(); onChanged();
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40 p-4">
      <div className="flex max-h-[85vh] w-full max-w-3xl flex-col overflow-hidden rounded-2xl bg-white shadow-2xl dark:bg-slate-800">
        <div className="flex items-center justify-between border-b border-slate-200 px-5 py-3 dark:border-slate-700">
          <h3 className="text-sm font-bold text-slate-800 dark:text-slate-100">Saved replies</h3>
          <button onClick={onClose} className="text-slate-400 hover:text-slate-600"><X className="h-4 w-4" /></button>
        </div>
        <div className="grid min-h-0 flex-1 grid-cols-1 md:grid-cols-[14rem_1fr]">
          <div className="overflow-y-auto border-b border-slate-200 p-2 md:border-b-0 md:border-r dark:border-slate-700">
            <button onClick={() => begin("new")} className="mb-1 flex w-full items-center gap-2 rounded-lg px-3 py-2 text-xs font-medium text-emerald-700 hover:bg-emerald-50 dark:text-emerald-300 dark:hover:bg-slate-700">
              <Plus className="h-3.5 w-3.5" /> New reply
            </button>
            {replies.map((r) => (
              <div key={r.id} className="group flex items-center gap-1 rounded-lg px-2 py-1.5 hover:bg-slate-50 dark:hover:bg-slate-700">
                {r.shared ? <Users className="h-3 w-3 shrink-0 text-slate-400" /> : <User className="h-3 w-3 shrink-0 text-slate-400" />}
                <span className="min-w-0 flex-1 truncate text-xs text-slate-700 dark:text-slate-200">{r.title}</span>
                <span className="text-[9px] uppercase text-slate-400">{r.channel}</span>
                {r.can_edit && (
                  <>
                    <button title="Edit" onClick={() => begin(r)} className="text-slate-400 hover:text-slate-700"><Pencil className="h-3 w-3" /></button>
                    <button title="Archive" disabled={busy} onClick={() => void archive(r)} className="text-slate-400 hover:text-rose-600"><Archive className="h-3 w-3" /></button>
                  </>
                )}
              </div>
            ))}
            {replies.length === 0 && <p className="px-3 py-2 text-xs text-slate-400">Nothing saved yet.</p>}
          </div>
          <div className="overflow-y-auto p-4">
            {!editing ? (
              <p className="text-xs text-slate-400">Choose a reply to edit, or start a new one.</p>
            ) : (
              <div className="space-y-3">
                <div className="grid grid-cols-[1fr_8rem] gap-2">
                  <label className="text-[11px] font-medium text-slate-500">Name
                    <input value={title} onChange={(e) => setTitle(e.target.value)} maxLength={80} className="mt-1 w-full rounded-lg border border-slate-200 px-2.5 py-1.5 text-sm dark:border-slate-600 dark:bg-slate-900" />
                  </label>
                  <label className="text-[11px] font-medium text-slate-500">Channel
                    <select value={ch} onChange={(e) => setCh(e.target.value as ReplyChannel)} className="mt-1 w-full rounded-lg border border-slate-200 px-2 py-1.5 text-sm dark:border-slate-600 dark:bg-slate-900">
                      <option value="email">Email</option><option value="sms">SMS</option><option value="whatsapp">WhatsApp</option>
                    </select>
                  </label>
                </div>
                {ch === "email" && (
                  <label className="block text-[11px] font-medium text-slate-500">Subject
                    <input value={subject} onChange={(e) => setSubject(e.target.value)} maxLength={200} className="mt-1 w-full rounded-lg border border-slate-200 px-2.5 py-1.5 text-sm dark:border-slate-600 dark:bg-slate-900" />
                  </label>
                )}
                <label className="block text-[11px] font-medium text-slate-500">Message
                  <textarea value={body} onChange={(e) => setBody(e.target.value)} rows={8} className="mt-1 w-full rounded-lg border border-slate-200 px-2.5 py-1.5 text-sm dark:border-slate-600 dark:bg-slate-900" />
                </label>
                <div className="flex flex-wrap gap-1">
                  {MERGE_FIELDS.map((f) => (
                    <button key={f.key} type="button" title={f.label} onClick={() => setBody((b) => `${b}{${f.key}}`)}
                      className="rounded-full bg-slate-100 px-2 py-0.5 text-[10px] font-medium text-slate-600 hover:bg-slate-200 dark:bg-slate-700 dark:text-slate-300">
                      {`{${f.key}}`}
                    </button>
                  ))}
                </div>
                <label className="flex items-center gap-2 text-xs text-slate-600 dark:text-slate-300">
                  <input type="checkbox" checked={shared} disabled={editing !== "new"} onChange={(e) => setShared(e.target.checked)} />
                  Share with the whole firm (managers only)
                </label>
                {err && <p className="rounded-lg bg-rose-50 px-3 py-2 text-xs text-rose-700">{err}</p>}
                <div className="flex justify-end gap-2">
                  <button onClick={() => setEditing(null)} className="rounded-lg px-3 py-1.5 text-xs text-slate-500 hover:bg-slate-100">Cancel</button>
                  <button onClick={() => void save()} disabled={busy || !title.trim() || !body.trim()} className="btn btn-primary bg-emerald-600 text-xs hover:bg-emerald-700 disabled:opacity-50">
                    {busy ? "Saving…" : "Save reply"}
                  </button>
                </div>
              </div>
            )}
            {err && !editing && <p className="mt-3 rounded-lg bg-rose-50 px-3 py-2 text-xs text-rose-700">{err}</p>}
          </div>
        </div>
      </div>
    </div>
  );
}
