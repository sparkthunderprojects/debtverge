import { useEffect, useMemo, useState } from "react";
import { Mail } from "lucide-react";
import { supabase } from "@/core/supabase";
import { renderTemplate, useFirmName, useTemplates } from "../../lib/document-hooks";
import { queueMessage } from "../../lib/outbox-hooks";
import { announceComplaintsChanged, type Complaint } from "../../lib/complaint-hooks";

/** Pick one of the complaint letters, fill in the gaps, and send it by email on the case conversation. */
export function ComplaintLetter({ c }: { c: Complaint }) {
  const { templates } = useTemplates();
  const firm = useFirmName();
  const letters = useMemo(() => templates.filter((t) => t.category === "complaints"), [templates]);
  const [open, setOpen] = useState(false);
  const [tplId, setTplId] = useState("");
  const [subject, setSubject] = useState("");
  const [body, setBody] = useState("");
  const [caseNo, setCaseNo] = useState("");
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => {
    if (!open || !c.case_id) return;
    supabase.from("debt_cases").select("case_number").eq("id", c.case_id).maybeSingle().then(({ data }) => setCaseNo((data as { case_number: string } | null)?.case_number ?? ""));
  }, [open, c.case_id]);

  const choose = (id: string) => {
    setTplId(id); setMsg(null); setErr(null);
    const t = letters.find((x) => x.id === id);
    if (!t) { setSubject(""); setBody(""); return; }
    const values = { client_name: c.complainant, case_number: caseNo, firm_name: firm, adviser_name: "", today: new Date().toLocaleDateString("en-GB", { day: "numeric", month: "long", year: "numeric" }) };
    setSubject(renderTemplate(t.subject, values)); setBody(renderTemplate(t.body, values));
  };

  if (!c.case_id) return null;
  if (!open) return <button onClick={() => setOpen(true)} className="inline-flex items-center gap-1 text-[11px] font-semibold text-slate-500 hover:text-slate-800 dark:hover:text-slate-200"><Mail className="h-3 w-3" /> Send a letter</button>;

  const unresolved = /\[[^\]]{2,}\]|\{\{\w+\}\}/.exec(body)?.[0] ?? null;
  const send = async () => {
    setBusy(true); setErr(null); setMsg(null);
    try {
      await queueMessage(c.case_id!, "email", subject, body);
      setMsg("Queued. It will show in the case conversation with its delivery status."); setBody(""); setTplId(""); announceComplaintsChanged();
    } catch (e) { setErr(e instanceof Error ? e.message : "Could not queue the letter"); } finally { setBusy(false); }
  };
  return (
    <div className="mt-2 w-full space-y-2 rounded-lg bg-slate-50 p-3 dark:bg-slate-800/50">
      <div className="flex items-center gap-2">
        <select value={tplId} onChange={(e) => choose(e.target.value)} className="input text-xs"><option value="">Choose a complaint letter…</option>{letters.map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}</select>
        <button onClick={() => setOpen(false)} className="text-[11px] text-slate-500 hover:underline">Close</button>
      </div>
      {tplId && (<>
        <input value={subject} onChange={(e) => setSubject(e.target.value)} className="input text-xs" aria-label="Subject" />
        <textarea value={body} onChange={(e) => setBody(e.target.value)} rows={10} className="input w-full text-xs" aria-label="Letter" />
        {unresolved && <p className="text-[11px] font-semibold text-amber-700">Fill in {unresolved} before sending.</p>}
        <div className="flex justify-end"><button disabled={busy || !!unresolved || !subject.trim() || !body.trim()} onClick={send} className="btn btn-primary text-xs">Send by email</button></div>
      </>)}
      {msg && <p className="text-[11px] text-emerald-700">{msg}</p>}
      {err && <p className="text-[11px] text-rose-600">{err}</p>}
    </div>
  );
}
