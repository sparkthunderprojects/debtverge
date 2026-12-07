import { useState } from "react";
import { Download, ChevronDown } from "lucide-react";
import { downloadTranscript } from "@/apps/debtverge/lib/search-hooks";

/** Download this conversation as a text file. Each download is recorded. */
export function TranscriptButton({ caseId, threadId }: { caseId: string; threadId: string }) {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  async function go(notes: boolean) {
    setOpen(false); setBusy(true); setErr(null);
    const e = await downloadTranscript(caseId, threadId, notes);
    setBusy(false); if (e) setErr(e);
  }
  return (
    <div className="relative">
      <button onClick={() => setOpen(!open)} disabled={busy} className="btn btn-secondary px-2.5 py-1.5 text-xs" title="Download this conversation">
        <Download className="h-3.5 w-3.5" />{busy ? "Preparing…" : "Transcript"}<ChevronDown className="h-3 w-3" />
      </button>
      {open && (
        <>
          <div className="fixed inset-0 z-10" onClick={() => setOpen(false)} />
          <div className="absolute right-0 top-full z-20 mt-1 w-60 rounded-xl border border-slate-200 bg-white p-1.5 text-xs shadow-xl dark:border-slate-600 dark:bg-slate-800">
            <button className="block w-full rounded-lg px-3 py-1.5 text-left hover:bg-slate-50 dark:hover:bg-slate-700" onClick={() => void go(false)}>Client-facing messages only</button>
            <button className="block w-full rounded-lg px-3 py-1.5 text-left hover:bg-slate-50 dark:hover:bg-slate-700" onClick={() => void go(true)}>Include private team notes</button>
            <p className="px-3 pt-1 text-[10px] text-slate-400">Downloads are recorded. Keep the file secure and delete it when finished.</p>
          </div>
        </>
      )}
      {err && <p className="absolute right-0 top-full z-20 mt-1 w-60 rounded-lg bg-rose-50 p-2 text-[11px] text-rose-700">{err}</p>}
    </div>
  );
}
