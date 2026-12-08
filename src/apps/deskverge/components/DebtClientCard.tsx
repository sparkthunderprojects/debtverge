import { useCallback, useEffect, useState } from "react";
import { Link2, Link2Off, Scale, ShieldAlert } from "lucide-react";
import { supabase } from "@/core/supabase";
import { appPath } from "@/core/apps-hooks";

interface ClientBrief { client_id?: string; display_name?: string; reference?: string | null; stage?: string; case_id?: string | null; case_number?: string | null; plan_type?: string | null; restricted?: boolean }
interface TicketClient { available: boolean; contact_id?: string; linked?: ClientBrief | null; suggestions?: ClientBrief[]; complaint_ref?: string | null; complaint_logged?: boolean }

const STAGE: Record<string, string> = { lead: "Lead", qualify: "Qualify", debtverge: "DMP", draftverge: "IVA drafting", ivaverge: "IVA supervision", closed: "Closed" };

/** For firms that also run the debt products: who this customer is in DebtVerge, and a way to hand a complaint over. */
export function DebtClientCard({ ticketId, canEdit, flagged, changedAt, onChanged }: { ticketId: string; canEdit: boolean; flagged: boolean; changedAt: string; onChanged: () => void }) {
  const [d, setD] = useState<TicketClient | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [logging, setLogging] = useState(false);
  const [summary, setSummary] = useState("");
  const load = useCallback(async () => {
    const { data } = await supabase.rpc("desk_ticket_client", { p_ticket: ticketId });
    setD((data ?? null) as TicketClient | null);
  }, [ticketId]);
  useEffect(() => { void load(); }, [load, changedAt]);

  if (!d || !d.available) return null;
  const link = async (clientId: string | null) => {
    if (!d.contact_id) return;
    setBusy(true); setErr(null);
    const { error } = await supabase.rpc("desk_contact_link", { p_contact: d.contact_id, p_client: clientId });
    setBusy(false);
    if (error) setErr(error.message); else { await load(); onChanged(); }
  };
  const logComplaint = async () => {
    setBusy(true); setErr(null);
    const { error } = await supabase.rpc("desk_complaint_to_debtverge", { p_ticket: ticketId, p_summary: summary });
    setBusy(false);
    if (error) setErr(error.message); else { setLogging(false); setSummary(""); await load(); onChanged(); }
  };
  const open = (b: ClientBrief) => (b.case_id ? `${appPath("debtverge")}?case=${b.case_id}` : null);
  const l = d.linked;

  return (
    <div className="rounded-lg border border-slate-200 p-3 dark:border-slate-700">
      <p className="mb-1.5 flex items-center gap-1.5 text-xs font-semibold text-slate-500"><Scale className="h-3.5 w-3.5" />Debt client</p>
      {l?.restricted && <p className="text-xs text-slate-600 dark:text-slate-300">This customer is linked to a restricted client record. Ask a manager if you need details.</p>}
      {l && !l.restricted && (
        <div className="space-y-1">
          <p className="font-medium text-slate-900 dark:text-slate-100">{l.display_name}</p>
          <p className="text-xs text-slate-500">{[l.reference, l.stage ? STAGE[l.stage] ?? l.stage : null, l.case_number].filter(Boolean).join(" · ")}</p>
          {open(l) && <a className="inline-block text-xs font-medium text-blue-600 underline" href={open(l)!}>Open in DebtVerge</a>}
        </div>
      )}
      {!l && (d.suggestions?.length ?? 0) > 0 && (
        <ul className="space-y-2">
          {d.suggestions!.map((s, i) => s.restricted ? (
            <li key={i} className="text-xs text-slate-600 dark:text-slate-300">A restricted client record matches this customer's email or phone. Ask a manager.</li>
          ) : (
            <li key={s.client_id} className="text-xs">
              <p className="text-slate-600 dark:text-slate-300">Matches by email or phone: <span className="font-medium text-slate-900 dark:text-slate-100">{s.display_name}</span> {s.reference ? `(${s.reference})` : ""}</p>
              {canEdit && <button className="btn-secondary mt-1 !py-1 text-xs" disabled={busy} onClick={() => void link(s.client_id!)}><Link2 className="h-3.5 w-3.5" />Link to this client</button>}
            </li>
          ))}
        </ul>
      )}
      {!l && (d.suggestions?.length ?? 0) === 0 && <p className="text-xs text-slate-500">No DebtVerge client matches this customer's email or phone.</p>}
      {l && !l.restricted && canEdit && <button className="mt-2 inline-flex items-center gap-1 text-xs text-slate-500 underline" disabled={busy} onClick={() => void link(null)}><Link2Off className="h-3 w-3" />Unlink</button>}

      {l && !l.restricted && canEdit && (
        d.complaint_logged ? (
          <p className="mt-2 flex items-center gap-1 text-xs text-emerald-700 dark:text-emerald-300"><ShieldAlert className="h-3.5 w-3.5" />Logged in DebtVerge as complaint {d.complaint_ref}</p>
        ) : logging ? (
          <div className="mt-2 space-y-2">
            <textarea className="input w-full text-xs" rows={3} maxLength={2000} placeholder="What is the complaint about?" value={summary} onChange={(e) => setSummary(e.target.value)} aria-label="Complaint summary" />
            <p className="text-xs text-slate-500">This opens a complaint on their case in DebtVerge. The usual deadlines start and the client is sent an acknowledgement.</p>
            <div className="flex gap-2">
              <button className="btn-primary !py-1 text-xs" disabled={busy || summary.trim().length < 10} onClick={() => void logComplaint()}>Log complaint</button>
              <button className="btn-ghost !py-1 text-xs" onClick={() => setLogging(false)}>Cancel</button>
            </div>
          </div>
        ) : (
          <button className={`mt-2 ${flagged ? "btn-primary" : "btn-secondary"} !py-1 text-xs`} onClick={() => setLogging(true)}><ShieldAlert className="h-3.5 w-3.5" />Log as a complaint in DebtVerge</button>
        )
      )}
      {err && <p className="mt-2 text-xs text-rose-600" role="alert">{err}</p>}
    </div>
  );
}
