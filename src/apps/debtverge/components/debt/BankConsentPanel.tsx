import { useEffect, useState } from "react";
import { Landmark } from "lucide-react";
import { supabase } from "@/core/supabase";

interface State { state: "none" | "accepted" | "expired" | "withdrawn"; accepted_at?: string; expires_at?: string; withdrawn_at?: string | null; bank_name?: string | null; days_left?: number }
interface Hist { accepted_at: string; expires_at: string; withdrawn_at: string | null; reason: string | null; bank_name: string | null }
const d = (x?: string | null) => (x ? new Date(x).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }) : "");

/** Whether the client has agreed to share their bank data, shown on the case. */
export function BankConsentPanel({ caseId }: { caseId: string }) {
  const [cur, setCur] = useState<State | null>(null); const [hist, setHist] = useState<Hist[]>([]);
  useEffect(() => {
    let live = true;
    supabase.rpc("dv_bank_consents", { p_case: caseId }).then(({ data }) => { if (live && data) { setCur((data as { current: State }).current); setHist((data as { history: Hist[] }).history); } });
    return () => { live = false; };
  }, [caseId]);
  if (!cur) return null;
  const tone = cur.state === "accepted" ? "text-emerald-700 dark:text-emerald-400" : cur.state === "expired" ? "text-amber-700 dark:text-amber-400" : "text-slate-600";
  const text = cur.state === "accepted" ? `Open banking accepted on ${d(cur.accepted_at)}${cur.bank_name ? ` (${cur.bank_name})` : ""}. Expires ${d(cur.expires_at)}${(cur.days_left ?? 99) <= 14 ? ` — ${cur.days_left} days left, ask the client to renew` : ""}.`
    : cur.state === "expired" ? `Open banking consent expired on ${d(cur.expires_at)}. Ask the client to renew it in their portal.`
    : cur.state === "withdrawn" ? `The client stopped sharing their bank data on ${d(cur.withdrawn_at)}.` : "The client has not agreed to share their bank data.";
  return (
    <section className="panel p-4" aria-label="Open banking consent">
      <div className="flex items-start gap-2"><Landmark className="mt-0.5 h-4 w-4 text-brand-600" /><div><h3 className="text-sm font-semibold">Open banking</h3><p className={`text-sm ${tone}`}>{text}</p>
        {hist.length > 1 && <details className="mt-1 text-xs text-slate-500"><summary>History</summary><ul className="mt-1 space-y-0.5">{hist.map((h, i) => <li key={i}>{d(h.accepted_at)} to {d(h.withdrawn_at ?? h.expires_at)}{h.reason ? ` (${h.reason})` : ""}</li>)}</ul></details>}</div></div>
    </section>
  );
}
