import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";
import { formatCurrency } from "@/core/format";

export type ReplyChannel = "email" | "sms" | "whatsapp";

export interface SavedReply {
  id: string; title: string; channel: ReplyChannel; subject: string | null; body: string;
  shared: boolean; mine: boolean; can_edit: boolean; updated_at: string;
}

/** The fields a reply may use. The database refuses any other {field}, so a typo can never reach a client. */
export const MERGE_FIELDS: { key: string; label: string }[] = [
  { key: "client_name", label: "Client's full name" },
  { key: "first_name", label: "Client's first name" },
  { key: "agent_name", label: "Your name" },
  { key: "case_number", label: "Case number" },
  { key: "total_debt", label: "Total debt" },
];

export interface MergeContext { clientName: string; agentName: string; caseNumber: string; totalDebt: number }

/** Fills the merge fields. A field with no value is left as written so the adviser sees it before sending. */
export function mergeReply(text: string, ctx: MergeContext): string {
  const first = ctx.clientName.trim().split(/\s+/)[0] ?? "";
  const values: Record<string, string> = {
    client_name: ctx.clientName.trim(),
    first_name: first,
    agent_name: ctx.agentName.trim(),
    case_number: ctx.caseNumber.trim(),
    total_debt: Number.isFinite(ctx.totalDebt) ? formatCurrency(ctx.totalDebt, "GBP") : "",
  };
  return text.replace(/\{([A-Za-z_]+)\}/g, (whole, key: string) => (values[key] ? values[key] : whole));
}

export function useSavedReplies(channel?: ReplyChannel) {
  const [replies, setReplies] = useState<SavedReply[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    const { data, error: e } = await supabase.rpc("dv_reply_list", { p_channel: channel ?? null });
    if (e) { setError(e.message); setReplies([]); } else { setError(null); setReplies((data ?? []) as SavedReply[]); }
    setLoading(false);
  }, [channel]);

  useEffect(() => { void load(); }, [load]);
  return { replies, loading, error, reload: load };
}

export async function saveReply(r: { id?: string | null; title: string; channel: ReplyChannel; subject: string; body: string; shared: boolean }): Promise<string | null> {
  const { error } = await supabase.rpc("dv_reply_save", {
    p_id: r.id ?? null, p_title: r.title, p_channel: r.channel, p_subject: r.channel === "email" ? r.subject : null, p_body: r.body, p_shared: r.shared,
  });
  return error ? error.message : null;
}

export async function archiveReply(id: string): Promise<string | null> {
  const { error } = await supabase.rpc("dv_reply_archive", { p_id: id });
  return error ? error.message : null;
}
