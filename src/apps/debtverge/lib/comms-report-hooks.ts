import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export interface CommsReport {
  from: string; to: string;
  totals: {
    new_conversations: number; client_messages: number; agent_replies: number; answered_pct: number | null;
    avg_response_minutes: number | null; median_response_minutes: number | null; avg_first_reply_hours: number | null;
    first_reply_within_1h_pct: number | null; waiting_no_reply: number;
  };
  heat: { dow: number; band: number; n: number }[];
  channels: { channel: string; n: number }[];
  tags: { tag: string; n: number }[];
  teammates: { name: string; replies: number; conversations: number; share_pct: number | null; avg_response_minutes: number | null }[];
}

export function isoDay(d: Date): string {
  const p = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
}

export function useCommsReport(from: string, to: string) {
  const [report, setReport] = useState<CommsReport | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    setLoading(true);
    const { data, error: e } = await supabase.rpc("dv_comms_report", { p_from: from, p_to: to });
    if (e) { setError(e.message); setReport(null); } else { setError(null); setReport(data as CommsReport); }
    setLoading(false);
  }, [from, to]);
  useEffect(() => { void load(); }, [load]);
  return { report, loading, error };
}
