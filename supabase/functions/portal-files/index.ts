import { createClient } from "npm:@supabase/supabase-js@2";

// Public (no JWT) file service for the client portal. The portal session is the only credential.
//   POST multipart (session, category, file)  -> stores the file for the client's own case and tells the adviser
//   POST json {session, doc}                  -> short-lived download link for a document shared with, or sent by, this client
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const HEX = /^[a-f0-9]{64}$/;
const UUID = /^[0-9a-f-]{36}$/;
const MAX = 8 * 1024 * 1024;
const TYPES: Record<string, string[]> = {
  "image/png": ["png"], "image/jpeg": ["jpg", "jpeg"], "image/webp": ["webp"], "application/pdf": ["pdf"],
  "text/csv": ["csv"], "text/plain": ["txt"],
};
const status = (e: { code?: string; message: string }) => (e.code === "28000" ? 401 : e.code === "54000" ? 429 : 400);

// The first bytes must match the type the client says the file is.
async function looksRight(file: File, mime: string): Promise<boolean> {
  const b = new Uint8Array(await file.slice(0, 8).arrayBuffer());
  if (mime === "application/pdf") return b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46;
  if (mime === "image/png") return b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47;
  if (mime === "image/jpeg") return b[0] === 0xff && b[1] === 0xd8;
  if (mime === "image/webp") return b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46;
  return true;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const ct = req.headers.get("content-type") ?? "";

  if (ct.includes("application/json")) {
    let b: { session?: string; doc?: string };
    try { b = await req.json(); } catch { return json({ error: "Bad request" }, 400); }
    if (!HEX.test(b.session ?? "") || !UUID.test(b.doc ?? "")) return json({ error: "Bad request" }, 400);
    const { data: path, error } = await db.rpc("portal_doc_path", { p_session: b.session, p_doc: b.doc });
    if (error) return json({ error: error.code === "28000" ? "Your session has ended. Please sign in again." : error.message }, status(error));
    if (!path) return json({ error: "That document is not available" }, 404);
    const { data, error: se } = await db.storage.from("case-documents").createSignedUrl(path, 120);
    if (se || !data) return json({ error: "That document could not be opened" }, 500);
    return json({ url: data.signedUrl });
  }

  let form: FormData;
  try { form = await req.formData(); } catch { return json({ error: "Send the file as a form upload" }, 400); }
  const session = String(form.get("session") ?? "");
  const category = String(form.get("category") ?? "");
  const file = form.get("file");
  if (!HEX.test(session)) return json({ error: "Your session has ended. Please sign in again." }, 401);
  if (!(file instanceof File) || file.size === 0) return json({ error: "Choose a file to send" }, 400);
  if (file.size > MAX) return json({ error: "Files can be up to 8 MB" }, 413);
  const ext = (file.name.split(".").pop() ?? "").toLowerCase();
  const mime = file.type;
  if (!TYPES[mime] || !TYPES[mime].includes(ext) || !(await looksRight(file, mime))) {
    return json({ error: "That file type is not accepted. Please send a PDF, a photo (JPG, PNG) or a CSV." }, 415);
  }

  const { data: ctx, error: ce } = await db.rpc("portal_session_service", { p_session: session });
  if (ce) return json({ error: ce.code === "28000" ? "Your session has ended. Please sign in again." : ce.message }, status(ce));
  if ((ctx?.uploads_today ?? 0) >= 20) return json({ error: "You have sent a lot of files today. Please try again tomorrow, or call us." }, 429);

  const safe = file.name.replace(/[^A-Za-z0-9._-]+/g, "_").slice(-80) || `file.${ext}`;
  const path = `${ctx.case_id}/client/${crypto.randomUUID().slice(0, 8)}-${safe}`;
  const { error: upErr } = await db.storage.from("case-documents").upload(path, file, { contentType: mime, upsert: false });
  if (upErr) return json({ error: "The file could not be uploaded. Please try again." }, 500);
  const { error } = await db.rpc("portal_record_upload", { p_session: session, p_category: category, p_name: file.name, p_path: path, p_mime: mime, p_size: file.size });
  if (error) {
    await db.storage.from("case-documents").remove([path]);
    return json({ error: error.message }, status(error));
  }
  return json({ ok: true });
});
