import { createClient } from "npm:@supabase/supabase-js@2";

// Public (no JWT): the help centre key or a ticket's private link token is the only credential.
// It can read published articles, open a request, and view, answer or rate one ticket by its own token.
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const HEX = /^[a-f0-9]{32}$/;

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  let b: Record<string, unknown>;
  try { b = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }
  const action = String(b.action ?? "");
  const key = String(b.key ?? "");
  const token = String(b.token ?? "");
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const notFound = () => json({ error: "This page is not available" }, 404);
  const fail = (error: { code?: string; message: string }) => {
    const status = error.code === "54000" ? 429 : error.code === "P0002" ? 404 : 400;
    return json({ error: status === 404 ? "This page is not available" : error.message }, status);
  };

  const keyed = ["home", "search", "article", "rate", "new", "chat_config", "chat_start"];
  if (keyed.includes(action) && !HEX.test(key)) return notFound();
  // brand colour (and whether chat is on) travels with the page data so the public pages can match the firm's look
  const withBrand = async (data: Record<string, unknown>) => {
    const { data: br } = await db.rpc("desk_portal_brand", { p_key: key, p_token: token });
    return json({ ...data, ...(br ?? {}) });
  };
  if (["ticket", "reply", "csat"].includes(action) && !HEX.test(token)) return notFound();

  if (action === "home") {
    const { data } = await db.rpc("desk_portal_home", { p_key: key });
    return data ? withBrand(data) : notFound();
  }
  if (action === "search") {
    const { data } = await db.rpc("desk_portal_search", { p_key: key, p_q: String(b.q ?? "").slice(0, 80) });
    return json({ results: data ?? [] });
  }
  if (action === "article") {
    const { data } = await db.rpc("desk_portal_article", { p_key: key, p_slug: String(b.slug ?? "").slice(0, 100) });
    return data ? withBrand(data) : notFound();
  }
  if (action === "rate") {
    await db.rpc("desk_portal_rate", { p_key: key, p_slug: String(b.slug ?? "").slice(0, 100), p_yes: b.yes === true });
    return json({ ok: true });
  }
  if (action === "new") {
    // A hidden field real visitors never fill in. Bots that do get a normal-looking answer and no ticket.
    if (typeof b.website === "string" && b.website.trim() !== "") return json({ number: 0, token: "" });
    const { data, error } = await db.rpc("desk_portal_new", {
      p_key: key, p_name: String(b.name ?? ""), p_email: String(b.email ?? ""), p_subject: String(b.subject ?? ""), p_body: String(b.message ?? ""),
    });
    return error ? fail(error) : json(data);
  }
  if (action === "ticket") {
    const { data } = await db.rpc("desk_portal_ticket", { p_token: token });
    return data ? withBrand(data) : notFound();
  }
  if (action === "chat_config") {
    const { data } = await db.rpc("desk_chat_config", { p_key: key });
    return data ? json(data) : notFound();
  }
  if (action === "chat_start") {
    if (typeof b.website === "string" && b.website.trim() !== "") return json({ number: 0, token: "" });
    const { data, error } = await db.rpc("desk_chat_start", { p_key: key, p_name: String(b.name ?? ""), p_email: String(b.email ?? ""), p_body: String(b.message ?? "") });
    return error ? fail(error) : json(data);
  }
  if (action === "reply") {
    const { error } = await db.rpc("desk_portal_reply", { p_token: token, p_body: String(b.message ?? "") });
    return error ? fail(error) : json({ ok: true });
  }
  if (action === "csat") {
    const { error } = await db.rpc("desk_portal_csat", { p_token: token, p_score: Number(b.score), p_comment: String(b.comment ?? "") });
    return error ? fail(error) : json({ ok: true });
  }
  return json({ error: "Unknown request" }, 400);
});
