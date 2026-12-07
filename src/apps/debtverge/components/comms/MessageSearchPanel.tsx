import { useState } from "react";
import { X, Search } from "lucide-react";
import { searchMessages, type SearchHit } from "@/apps/debtverge/lib/search-hooks";
import { relativeTime } from "@/core/format";

/** Search the words inside messages, on cases the person may see. */
export function MessageSearchPanel({ onClose, onOpen }: { onClose: () => void; onOpen: (threadId: string) => void }) {
  const [q, setQ] = useState("");
  const [hits, setHits] = useState<SearchHit[] | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function go(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true); setErr(null);
    const r = await searchMessages(q);
    setBusy(false);
    if (r.error) { setErr(r.error); setHits(null); } else setHits(r.hits);
  }

  return (
    <div className="fixed inset-0 z-50 flex items-start justify-center bg-slate-900/40 p-4 pt-16">
      <div className="flex max-h-[80vh] w-full max-w-xl flex-col rounded-2xl bg-white shadow-xl dark:bg-slate-900">
        <div className="flex items-center justify-between border-b border-slate-200 px-4 py-3 dark:border-slate-700">
          <h2 className="flex items-center gap-2 text-sm font-semibold"><Search className="h-4 w-4" />Search messages</h2>
          <button onClick={onClose} aria-label="Close"><X className="h-4 w-4" /></button>
        </div>
        <form onSubmit={go} className="flex gap-2 border-b border-slate-100 px-4 py-2 dark:border-slate-800">
          <input autoFocus value={q} onChange={(e) => setQ(e.target.value)} maxLength={100} placeholder="Words in a message or subject (3 or more letters)" className="input flex-1 text-sm" />
          <button type="submit" disabled={busy || q.trim().length < 3} className="btn btn-primary text-sm disabled:opacity-50">{busy ? "Searching…" : "Search"}</button>
        </form>
        <div className="overflow-y-auto p-2">
          {err && <p className="p-2 text-xs text-rose-600">{err}</p>}
          {hits && hits.length === 0 && <p className="p-2 text-xs text-slate-400">No messages found on cases you can see.</p>}
          {hits?.map((h, i) => (
            <button key={`${h.thread_id}-${i}`} onClick={() => { onOpen(h.thread_id); onClose(); }} className="block w-full rounded-lg px-3 py-2 text-left hover:bg-slate-50 dark:hover:bg-slate-800">
              <div className="flex justify-between text-[11px] text-slate-500"><span className="font-medium text-slate-700 dark:text-slate-200">{h.client} · {h.case_number}</span><span>{relativeTime(h.at)}</span></div>
              <p className="mt-0.5 text-xs text-slate-600 dark:text-slate-300">{h.snippet}</p>
              <p className="mt-0.5 text-[10px] uppercase tracking-wide text-slate-400">{h.channel === "internal_note" ? "private note" : `${h.direction === "inbound" ? "from client" : "from us"} · ${h.channel}`}</p>
            </button>
          ))}
          {hits && hits.length > 0 && <p className="p-2 text-[10px] text-slate-400">Opens the conversation in your inbox. If it is closed or filtered out, clear the filters to see it.</p>}
        </div>
      </div>
    </div>
  );
}
