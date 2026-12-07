import { supabase } from "@/core/supabase";

export interface SearchHit { thread_id: string; case_id: string; case_number: string; client: string; channel: string; direction: string; at: string; snippet: string }
export interface Transcript { case_number: string; client: string; exported_at: string; include_notes: boolean; messages: { at: string; who: string; channel: string; subject: string | null; body: string | null; status: string | null }[] }

export async function searchMessages(q: string): Promise<{ hits: SearchHit[]; error: string | null }> {
  const { data, error } = await supabase.rpc("dv_comms_search", { p_query: q, p_limit: 30 });
  return { hits: (data ?? []) as SearchHit[], error: error ? error.message : null };
}

/** Fetch a transcript (recorded in the export log) and download it as a plain text file. */
export async function downloadTranscript(caseId: string, threadId: string, includeNotes: boolean): Promise<string | null> {
  const { data, error } = await supabase.rpc("dv_comms_transcript", { p_case: caseId, p_thread: threadId, p_include_notes: includeNotes });
  if (error) return error.message;
  const t = data as Transcript;
  const lines = [
    `Conversation with ${t.client}`, `Case reference: ${t.case_number}`, `Exported: ${new Date(t.exported_at).toLocaleString("en-GB")}`,
    t.include_notes ? "Includes private team notes." : "Client-facing messages only.", "",
  ];
  for (const m of t.messages) {
    lines.push(`[${new Date(m.at).toLocaleString("en-GB")}] ${m.who} (${m.channel}${m.status && m.status !== "delivered" ? `, ${m.status}` : ""})`);
    if (m.subject) lines.push(`Subject: ${m.subject}`);
    lines.push(m.body ?? "", "");
  }
  const blob = new Blob([lines.join("\n")], { type: "text/plain;charset=utf-8" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url; a.download = `conversation-${t.case_number}.txt`.replace(/[^A-Za-z0-9._-]/g, "_");
  document.body.appendChild(a); a.click(); a.remove(); URL.revokeObjectURL(url);
  return null;
}
