import { useState } from "react";
import { Sparkles, ChevronDown, X, Undo2 } from "lucide-react";
import { useAiSettings, requestAiDraft, ENHANCE_OPTIONS, TRANSLATE_LANGUAGES, type AiResult, type EnhanceHow } from "@/apps/debtverge/lib/ai-hooks";

type Summary = Extract<AiResult, { kind: "summary" }>;

/** Draft help for the composer. Everything it makes is a draft in the box for the adviser to read, change and send themselves. */
export function AiAssist({ caseId, threadId, channel, body, onBody, mergeReply }: {
  caseId: string; threadId: string; channel: string; body: string; onBody: (text: string) => void; mergeReply: (text: string) => string;
}) {
  const { enabled, loaded } = useAiSettings();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [summary, setSummary] = useState<Summary | null>(null);
  const [notes, setNotes] = useState<string[]>([]);
  const [before, setBefore] = useState<string | null>(null);
  const [guidance, setGuidance] = useState("");
  if (!loaded || !enabled) return null;

  async function run(label: string, payload: Record<string, unknown>) {
    setOpen(false); setBusy(label); setError(null);
    const { result, error: e } = await requestAiDraft({ case_id: caseId, thread_id: threadId, channel, ...payload });
    setBusy(null);
    if (e || !result) { setError(e ?? "No draft came back."); return; }
    if (result.kind === "summary") setSummary(result);
    else if (result.kind === "suggest_reply") { setBefore(body); onBody(mergeReply(result.reply)); setNotes(result.notes_for_adviser); }
    else { setBefore(body); onBody(result.text); setNotes([]); }
  }
  const item = "block w-full rounded-lg px-3 py-1.5 text-left text-xs hover:bg-slate-50 dark:hover:bg-slate-700";

  return (
    <div className="relative">
      <button onClick={() => setOpen(!open)} disabled={!!busy} className="flex items-center gap-1.5 rounded-lg px-2.5 py-1.5 text-xs font-medium text-violet-600 hover:bg-violet-50 disabled:opacity-60 dark:text-violet-300 dark:hover:bg-violet-500/10">
        <Sparkles className="h-3.5 w-3.5" />{busy ? `${busy}…` : "AI help"}<ChevronDown className="h-3 w-3" />
      </button>
      {open && (
        <>
          <div className="fixed inset-0 z-10" onClick={() => setOpen(false)} />
          <div className="absolute bottom-full left-0 z-20 mb-1 w-72 rounded-xl border border-slate-200 bg-white p-1.5 shadow-xl dark:border-slate-600 dark:bg-slate-800">
            <button className={item} onClick={() => void run("Summarising", { kind: "summary" })}>Summarise this conversation</button>
            <div className="px-2 py-1">
              <input value={guidance} onChange={(e) => setGuidance(e.target.value)} maxLength={500} placeholder="Optional: what the reply should do" className="input mb-1 w-full text-xs" />
              <button className="btn btn-secondary w-full px-2 py-1 text-xs" onClick={() => void run("Drafting", { kind: "suggest_reply", guidance })}>Suggest a reply</button>
            </div>
            <p className="px-3 pt-1 text-[10px] font-bold uppercase tracking-wide text-slate-400">Improve what I wrote</p>
            {ENHANCE_OPTIONS.map((o) => (
              <button key={o.value} disabled={!body.trim()} className={`${item} disabled:opacity-40`} onClick={() => void run("Improving", { kind: "enhance", text: body, instruction: o.value as EnhanceHow })}>{o.label}</button>
            ))}
            <select disabled={!body.trim()} defaultValue="" className="input mx-2 my-1 w-[calc(100%-1rem)] text-xs disabled:opacity-40"
              onChange={(e) => { if (e.target.value) void run("Translating", { kind: "enhance", text: body, instruction: "translate", language: e.target.value }); e.target.value = ""; }}>
              <option value="">Translate into…</option>
              {TRANSLATE_LANGUAGES.map((l) => <option key={l} value={l}>{l}</option>)}
            </select>
            <p className="px-3 pb-1 text-[10px] text-slate-400">Drafts only. Check every word before you send. Email addresses and phone numbers are removed first.</p>
          </div>
        </>
      )}
      {(error || summary || before !== null) && (
        <div className="fixed bottom-24 right-6 z-30 w-96 max-w-[90vw] rounded-xl border border-violet-200 bg-white p-3 text-xs shadow-xl dark:border-violet-500/30 dark:bg-slate-800">
          <div className="mb-1 flex items-center justify-between">
            <span className="flex items-center gap-1 font-semibold text-violet-700 dark:text-violet-300"><Sparkles className="h-3 w-3" />AI draft: check before use</span>
            <button aria-label="Close" onClick={() => { setError(null); setSummary(null); setBefore(null); setNotes([]); }}><X className="h-3.5 w-3.5" /></button>
          </div>
          {error && <p className="text-rose-600">{error}</p>}
          {summary && (
            <div className="space-y-1.5">
              <p>{summary.summary}</p>
              {summary.client_asks.length > 0 && <div><p className="font-medium">Client asks</p><ul className="list-disc pl-4">{summary.client_asks.map((x, i) => <li key={i}>{x}</li>)}</ul></div>}
              {summary.open_points.length > 0 && <div><p className="font-medium">Still open</p><ul className="list-disc pl-4">{summary.open_points.map((x, i) => <li key={i}>{x}</li>)}</ul></div>}
              {summary.vulnerability_signs.length > 0 && <div className="text-amber-700 dark:text-amber-300"><p className="font-medium">Possible vulnerability signs</p><ul className="list-disc pl-4">{summary.vulnerability_signs.map((x, i) => <li key={i}>{x}</li>)}</ul></div>}
            </div>
          )}
          {before !== null && !summary && (
            <div className="space-y-1.5">
              <p>The draft is in the message box. Read it and change anything before sending.</p>
              {notes.length > 0 && <ul className="list-disc pl-4 text-amber-700 dark:text-amber-300">{notes.map((x, i) => <li key={i}>{x}</li>)}</ul>}
              <button className="flex items-center gap-1 text-blue-600 hover:underline" onClick={() => { onBody(before); setBefore(null); setNotes([]); }}><Undo2 className="h-3 w-3" />Put back what I had</button>
            </div>
          )}
        </div>
      )}
    </div>
  );
}
