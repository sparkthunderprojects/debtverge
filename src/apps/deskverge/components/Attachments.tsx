import { useCallback, useEffect, useState } from "react";
import { Download, FileText, Paperclip } from "lucide-react";
import { supabase } from "@/core/supabase";

interface Attachment { id: string; path: string; name: string; mime_type: string | null; size_bytes: number; by: string | null; created_at: string }
const MAX = 10 * 1024 * 1024;
const OK = ["image/png", "image/jpeg", "image/gif", "image/webp", "application/pdf", "text/plain", "text/csv", "application/zip", "application/msword",
  "application/vnd.openxmlformats-officedocument.wordprocessingml.document", "application/vnd.ms-excel", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"];
const size = (n: number) => (n >= 1048576 ? `${(n / 1048576).toFixed(1)} MB` : `${Math.max(1, Math.round(n / 1024))} KB`);

/** Files on a ticket: stored privately, opened through a short-lived link. */
export function Attachments({ ticketId, orgId, canEdit, onChanged }: { ticketId: string; orgId: string | null; canEdit: boolean; onChanged: () => void }) {
  const [files, setFiles] = useState<Attachment[]>([]);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.rpc("desk_attachment_list", { p_ticket: ticketId });
    setFiles((data ?? []) as Attachment[]);
  }, [ticketId]);
  useEffect(() => { void load(); }, [load]);

  const upload = async (list: FileList | null) => {
    if (!list || !list.length || !orgId) return;
    setBusy(true); setErr(null);
    for (const f of Array.from(list)) {
      if (f.size > MAX) { setErr(`${f.name} is over 10 MB.`); continue; }
      if (!OK.includes(f.type)) { setErr(`${f.name}: this type of file can't be added. Use images, PDF, Word, Excel, text or zip.`); continue; }
      const safe = f.name.replace(/[^A-Za-z0-9._ -]/g, "_").slice(-120);
      const path = `${orgId}/${ticketId}/${crypto.randomUUID().slice(0, 8)}-${safe}`;
      const up = await supabase.storage.from("desk-files").upload(path, f, { contentType: f.type, upsert: false });
      if (up.error) { setErr(up.error.message); continue; }
      const { error } = await supabase.rpc("desk_attachment_add", { p_ticket: ticketId, p_path: path, p_name: f.name, p_mime: f.type, p_size: f.size });
      if (error) setErr(error.message);
    }
    setBusy(false);
    await load();
    onChanged();
  };
  const open = async (a: Attachment) => {
    const { data, error } = await supabase.storage.from("desk-files").createSignedUrl(a.path, 60, { download: a.name });
    if (error || !data) { setErr(error?.message ?? "Could not open the file."); return; }
    window.open(data.signedUrl, "_blank", "noopener");
  };
  return (
    <div>
      <p className="label">Files</p>
      {files.length === 0 && <p className="text-xs text-slate-400">No files yet.</p>}
      <ul className="space-y-1">
        {files.map((a) => (
          <li key={a.id}>
            <button className="flex w-full items-center gap-2 rounded-md px-1 py-1 text-left hover:bg-slate-100 dark:hover:bg-slate-800" onClick={() => void open(a)} title={`Added by ${a.by ?? "someone"}`}>
              <FileText className="h-4 w-4 shrink-0 text-slate-400" />
              <span className="min-w-0 flex-1 truncate text-xs text-slate-700 dark:text-slate-200">{a.name}</span>
              <span className="shrink-0 text-[11px] text-slate-400">{size(a.size_bytes)}</span>
              <Download className="h-3.5 w-3.5 shrink-0 text-slate-400" />
            </button>
          </li>
        ))}
      </ul>
      {canEdit && (
        <label className={`btn-secondary mt-2 cursor-pointer !py-1 text-xs ${busy ? "pointer-events-none opacity-60" : ""}`}>
          <Paperclip className="h-3.5 w-3.5" />{busy ? "Adding…" : "Add file"}
          <input type="file" multiple className="sr-only" onChange={(e) => { void upload(e.target.files); e.target.value = ""; }} />
        </label>
      )}
      {err && <p className="mt-1 text-xs text-rose-600" role="alert">{err}</p>}
    </div>
  );
}
