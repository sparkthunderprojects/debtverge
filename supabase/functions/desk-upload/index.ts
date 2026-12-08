import { createClient } from "npm:@supabase/supabase-js@2";

// Public (no JWT): a customer attaches a file to their own ticket. The ticket's private link token is the only credential.
// The file goes to the private desk-files bucket under the ticket's own folder, then is registered on the ticket.
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const HEX = /^[a-f0-9]{32}$/;
const MAX = 5 * 1024 * 1024;
const TYPES: Record<string, string[]> = {
  "image/png": ["png"], "image/jpeg": ["jpg", "jpeg"], "image/gif": ["gif"], "image/webp": ["webp"], "application/pdf": ["pdf"],
  "text/plain": ["txt"], "text/csv": ["csv"], "application/zip": ["zip"],
  "application/msword": ["doc"], "application/vnd.openxmlformats-officedocument.wordprocessingml.document": ["docx"],
  "application/vnd.ms-excel": ["xls"], "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": ["xlsx"],
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  let form: FormData;
  try { form = await req.formData(); } catch { return json({ error: "Send the file as a form upload" }, 400); }
  const token = String(form.get("token") ?? "");
  const file = form.get("file");
  if (!HEX.test(token)) return json({ error: "This page is not available" }, 404);
  if (!(file instanceof File) || file.size === 0) return json({ error: "Choose a file to send" }, 400);
  if (file.size > MAX) return json({ error: "Files can be up to 5 MB" }, 413);
  const ext = (file.name.split(".").pop() ?? "").toLowerCase();
  const mime = file.type;
  if (!TYPES[mime] || !TYPES[mime].includes(ext)) return json({ error: "That file type is not accepted. Try a picture, PDF, text, Word or Excel file." }, 415);

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: ref, error: refErr } = await db.rpc("desk_portal_ticket_ref", { p_token: token });
  if (refErr) return json({ error: refErr.message }, refErr.code === "54000" ? 429 : 400);
  if (!ref) return json({ error: "This page is not available" }, 404);

  const safe = file.name.replace(/[^A-Za-z0-9._-]+/g, "_").slice(-80) || `file.${ext}`;
  const path = `${ref.org}/${ref.ticket}/${crypto.randomUUID().slice(0, 8)}-${safe}`;
  const { error: upErr } = await db.storage.from("desk-files").upload(path, file, { contentType: mime, upsert: false });
  if (upErr) return json({ error: "The file could not be uploaded. Please try again." }, 500);
  const { error } = await db.rpc("desk_portal_attach", { p_token: token, p_path: path, p_name: file.name, p_mime: mime, p_size: file.size });
  if (error) {
    await db.storage.from("desk-files").remove([path]);
    return json({ error: error.message }, 400);
  }
  return json({ ok: true });
});
