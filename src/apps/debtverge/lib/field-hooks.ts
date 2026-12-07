import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export type FieldType = "text" | "longtext" | "number" | "date" | "dropdown" | "checkbox";
export const FIELD_TYPES: { value: FieldType; label: string }[] = [
  { value: "text", label: "Short text" }, { value: "longtext", label: "Long text" }, { value: "number", label: "Number" },
  { value: "date", label: "Date" }, { value: "dropdown", label: "Dropdown" }, { value: "checkbox", label: "Tick box" },
];

export interface CustomField { id: string; target: "thread" | "case"; key: string; label: string; field_type: FieldType; options: string[]; is_active: boolean }
export interface FieldDraft { key?: string; target: "thread" | "case"; label: string; field_type: FieldType; options: string[]; is_active: boolean }

export function useCustomFields() {
  const [fields, setFields] = useState<CustomField[]>([]);
  const [canEdit, setCanEdit] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    const { data, error: e } = await supabase.rpc("dv_field_list");
    if (e) { setError(e.message); return; }
    const d = data as { can_edit: boolean; fields: CustomField[] };
    setError(null); setCanEdit(!!d.can_edit); setFields(d.fields ?? []);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { fields, canEdit, error, reload: load };
}

export async function saveFields(list: FieldDraft[]): Promise<string | null> {
  const { error } = await supabase.rpc("dv_field_save", { p_fields: list });
  return error ? error.message : null;
}

/** Recorded values on one conversation and its client, keyed by field id. */
export function useFieldValues(threadId: string, caseId: string) {
  const [values, setValues] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    let live = true;
    setValues({});
    supabase.rpc("dv_field_values_get", { p_thread: threadId, p_case: caseId }).then(({ data, error: e }) => {
      if (!live) return;
      if (e) setError(e.message); else { setError(null); setValues((data ?? {}) as Record<string, string>); }
    });
    return () => { live = false; };
  }, [threadId, caseId]);
  return { values, setValues, error };
}

export async function setFieldValue(field: CustomField, threadId: string, caseId: string, value: string): Promise<string | null> {
  const { error } = await supabase.rpc("dv_field_value_set", {
    p_field: field.id, p_thread: field.target === "thread" ? threadId : null, p_case: caseId, p_value: value,
  });
  return error ? error.message : null;
}
