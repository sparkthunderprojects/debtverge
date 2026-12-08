import { useEffect, useState } from "react";
import { supabase } from "./supabase";

/**
 * Helpdesk tickets for a debt case, for apps that show them (DebtVerge's case view).
 * The answer comes from the database, which only returns tickets when the firm has DeskVerge,
 * the signed-in person may view it, and the client is readable by them. Otherwise `available` is false.
 */
export interface HelpdeskTicketBrief {
  id: string;
  number: number | string;
  subject: string;
  status_key: string;
  complaint: "unhappy" | "complaint" | "formal" | null;
  solved: boolean;
  last_message_at: string;
}

export interface CaseHelpdesk {
  available: boolean;
  total: number;
  open: number;
  tickets: HelpdeskTicketBrief[];
}

export function useCaseHelpdesk(caseId: string | null) {
  const [data, setData] = useState<CaseHelpdesk | null>(null);
  useEffect(() => {
    let live = true;
    setData(null);
    if (!caseId) return;
    void (async () => {
      const { data: r, error } = await supabase.rpc("core_case_helpdesk", { p_case: caseId });
      if (!live) return;
      const x = r as Partial<CaseHelpdesk> | null;
      if (error || !x || !x.available) { setData(null); return; }
      setData({ available: true, total: x.total ?? 0, open: x.open ?? 0, tickets: x.tickets ?? [] });
    })();
    return () => { live = false; };
  }, [caseId]);
  return data;
}
