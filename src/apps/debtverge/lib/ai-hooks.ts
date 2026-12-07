import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export type EnhanceHow = "fix" | "shorten" | "lengthen" | "friendlier" | "formal" | "plain" | "translate";
export const ENHANCE_OPTIONS: { value: EnhanceHow; label: string }[] = [
  { value: "fix", label: "Fix spelling and grammar" }, { value: "shorten", label: "Make shorter" }, { value: "lengthen", label: "Make fuller" },
  { value: "friendlier", label: "Friendlier tone" }, { value: "formal", label: "More formal" }, { value: "plain", label: "Plain English" },
];
export const TRANSLATE_LANGUAGES = ["Welsh", "Polish", "Urdu", "Punjabi", "Bengali", "Gujarati", "Arabic", "Romanian", "Spanish", "French"];

export type AiResult =
  | { kind: "summary"; summary: string; client_asks: string[]; open_points: string[]; vulnerability_signs: string[] }
  | { kind: "suggest_reply"; reply: string; notes_for_adviser: string[]; vulnerable_on_file: boolean }
  | { kind: "enhance"; text: string };

export function useAiSettings() {
  const [enabled, setEnabled] = useState(false);
  const [canEdit, setCanEdit] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const load = useCallback(async () => {
    const { data } = await supabase.rpc("dv_comms_ai_settings_get");
    const d = data as { enabled: boolean; can_edit: boolean } | null;
    setEnabled(!!d?.enabled); setCanEdit(!!d?.can_edit); setLoaded(true);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { enabled, canEdit, loaded, reload: load };
}

export async function setAiEnabled(on: boolean): Promise<string | null> {
  const { error } = await supabase.rpc("dv_comms_ai_settings_set", { p_enabled: on });
  return error ? error.message : null;
}

/** Ask for a draft. Never sends anything; the adviser reads and decides. */
export async function requestAiDraft(body: Record<string, unknown>): Promise<{ result?: AiResult; error?: string }> {
  const { data, error } = await supabase.functions.invoke("comms-ai-draft", { body });
  if (error) {
    let msg = "AI help could not be reached. Try again.";
    try { const j = await (error as unknown as { context: Response }).context.json(); if (j?.error) msg = String(j.error); } catch { /* keep the default */ }
    return { error: msg };
  }
  return { result: data as AiResult };
}
