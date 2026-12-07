import { useState } from "react";
import { X, Sparkles } from "lucide-react";
import { useAiSettings, setAiEnabled } from "@/apps/debtverge/lib/ai-hooks";

export function AiSettingsPanel({ onClose }: { onClose: () => void }) {
  const { enabled, canEdit, reload } = useAiSettings();
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  async function toggle() {
    setBusy(true); setErr(null);
    const e = await setAiEnabled(!enabled);
    setBusy(false); if (e) setErr(e); else void reload();
  }
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40 p-4">
      <div className="w-full max-w-md rounded-2xl bg-white p-4 shadow-xl dark:bg-slate-900">
        <div className="mb-3 flex items-center justify-between">
          <h2 className="flex items-center gap-2 text-sm font-semibold"><Sparkles className="h-4 w-4" />AI help for advisers</h2>
          <button onClick={onClose} aria-label="Close"><X className="h-4 w-4" /></button>
        </div>
        <p className="mb-2 text-xs text-slate-600 dark:text-slate-300">When this is on, advisers can ask for a conversation summary, a suggested reply, or help improving a message they have written. The AI only produces a draft in the message box. Nothing is ever sent to a client automatically.</p>
        <ul className="mb-3 list-disc pl-4 text-xs text-slate-500">
          <li>The conversation text is sent to an AI service to produce the draft. Email addresses, phone numbers and the case reference are removed first.</li>
          <li>Private notes are used only for summaries, never for reply drafts.</li>
          <li>Each use is recorded (who, which conversation, what kind) without the message text. Each adviser is limited to 60 uses an hour.</li>
          <li>Check your privacy notice and data processing terms cover this before switching it on.</li>
        </ul>
        {err && <p className="mb-2 text-xs text-rose-600">{err}</p>}
        {canEdit ? (
          <button onClick={() => void toggle()} disabled={busy} className={`btn text-sm ${enabled ? "btn-secondary" : "btn-primary"}`}>{enabled ? "Switch off" : "Switch on"}</button>
        ) : <p className="text-xs text-slate-500">Only a manager can change this.</p>}
        <p className="mt-2 text-xs text-slate-500">Currently {enabled ? "on" : "off"} for your firm.</p>
      </div>
    </div>
  );
}
