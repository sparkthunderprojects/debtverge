import { createClient } from "npm:@supabase/supabase-js@2";

// Public (no JWT): the form's public key is the only credential. It can show a form's title
// and turn a submitted request into a ticket. It cannot read tickets.
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  let b: Record<string, unknown>;
  try { b = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }
  const key = String(b.key ?? "");
  if (!/^[a-f0-9]{32}$/.test(key)) return json({ error: "This form is not available" }, 404);

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  if (b.action === "info") {
    const { data } = await db.rpc("desk_form_public", { p_key: key });
    if (!data) return json({ error: "This form is not available" }, 404);
    return json(data);
  }

  // A hidden field real visitors never fill in. Bots that do get a normal-looking answer and no ticket.
  if (typeof b.website === "string" && b.website.trim() !== "") return json({ message: "Thank you." });

  const { data, error } = await db.rpc("desk_intake", {
    p_key: key, p_name: String(b.name ?? ""), p_email: String(b.email ?? ""), p_subject: String(b.subject ?? ""), p_body: String(b.message ?? ""),
  });
  if (error) {
    const status = error.code === "54000" ? 429 : error.code === "P0002" ? 404 : 400;
    return json({ error: status === 404 ? "This form is not available" : error.message }, status);
  }
  return json({ number: (data as { number: number }).number, message: (data as { message: string }).message });
});
