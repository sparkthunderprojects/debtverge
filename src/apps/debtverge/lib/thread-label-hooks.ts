import { useCallback, useEffect, useMemo, useState } from "react";
import { supabase } from "@/core/supabase";

export type StatusTone = "slate" | "blue" | "amber" | "rose" | "emerald" | "violet";
export const STATUS_TONES: StatusTone[] = ["slate", "blue", "amber", "rose", "emerald", "violet"];

export interface ThreadStatus { key: string; label: string; tone: StatusTone; is_active: boolean }
export interface ThreadLabel { thread_id: string; status: string | null; tags: string[] }

export const TONE_CLASS: Record<StatusTone, string> = {
  slate: "bg-slate-100 text-slate-600 dark:bg-slate-700 dark:text-slate-300",
  blue: "bg-blue-100 text-blue-700 dark:bg-blue-500/20 dark:text-blue-300",
  amber: "bg-amber-100 text-amber-700 dark:bg-amber-500/20 dark:text-amber-300",
  rose: "bg-rose-100 text-rose-700 dark:bg-rose-500/20 dark:text-rose-300",
  emerald: "bg-emerald-100 text-emerald-700 dark:bg-emerald-500/20 dark:text-emerald-300",
  violet: "bg-violet-100 text-violet-700 dark:bg-violet-500/20 dark:text-violet-300",
};

/** The firm's thread statuses plus the status and tags on every thread this person may read. */
export function useThreadLabels() {
  const [statuses, setStatuses] = useState<ThreadStatus[]>([]);
  const [canEditStatuses, setCanEdit] = useState(false);
  const [labels, setLabels] = useState<ThreadLabel[]>([]);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    const [s, l] = await Promise.all([supabase.rpc("dv_thread_status_list"), supabase.rpc("dv_thread_labels_list")]);
    if (s.error || l.error) { setError((s.error ?? l.error)!.message); return; }
    setError(null);
    const sd = s.data as { statuses: ThreadStatus[]; can_edit: boolean };
    setStatuses(sd.statuses ?? []); setCanEdit(!!sd.can_edit); setLabels((l.data ?? []) as ThreadLabel[]);
  }, []);
  useEffect(() => { void load(); }, [load]);

  const byThread = useMemo(() => new Map(labels.map((x) => [x.thread_id, x])), [labels]);
  const statusByKey = useMemo(() => new Map(statuses.map((x) => [x.key, x])), [statuses]);
  const allTags = useMemo(() => Array.from(new Set(labels.flatMap((x) => x.tags))).sort(), [labels]);
  return { statuses, canEditStatuses, labels, byThread, statusByKey, allTags, error, reload: load };
}

export async function setThreadLabel(threadId: string, status: string | null, tags: string[]): Promise<string | null> {
  const { error } = await supabase.rpc("dv_thread_label_set", { p_thread: threadId, p_status: status, p_tags: tags });
  return error ? error.message : null;
}

export async function saveThreadStatuses(list: { key?: string; label: string; tone: StatusTone; is_active: boolean }[]): Promise<string | null> {
  const { error } = await supabase.rpc("dv_thread_status_save", { p_statuses: list });
  return error ? error.message : null;
}
