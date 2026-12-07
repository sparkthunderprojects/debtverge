import { createClient } from "npm:@supabase/supabase-js@2";

// Resend webhook for mail sent to <inbox>@desk.debtverge.com. Every request is checked against the
// webhook signing secret (Svix scheme) before anything is read. Mail becomes a ticket, or an addition to the
// ticket named in the reply address.
const ok = () => new Response("ok", { status: 200 });

async function validSignature(id: string, ts: string, body: string, header: string, secret: string): Promise<boolean> {
  if (!id || !ts || !header || !secret) return false;
  if (Math.abs(Date.now() / 1000 - Number(ts)) > 300) return false;           // replayed or stale
  const raw = secret.startsWith("whsec_") ? secret.slice(6) : secret;
  const keyBytes = Uint8Array.from(atob(raw), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("raw", keyBytes, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${id}.${ts}.${body}`)));
  const expected = btoa(String.fromCharCode(...mac));
  return header.split(" ").some((p) => {
    const sig = p.split(",")[1] ?? "";
    if (sig.length !== expected.length) return false;
    let d = 0;
    for (let i = 0; i < sig.length; i++) d |= sig.charCodeAt(i) ^ expected.charCodeAt(i);
    return d === 0;
  });
}

function parseAddress(s: string): { email: string; name: string } {
  const m = s.match(/^\s*"?([^"<]*?)"?\s*<([^>]+)>\s*$/);
  return m ? { name: m[1].trim(), email: m[2].trim().toLowerCase() } : { name: "", email: s.trim().toLowerCase() };
}

// Keep what the customer just wrote; drop the quoted conversation below it.
function stripQuoted(text: string): string {
  const lines = text.replace(/\r/g, "").split("\n");
  const out: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    const l = lines[i];
    if (/^\s*>/.test(l)) continue;
    if (/^On .+wrote:\s*$/i.test(l) || /^-{2,}\s*Original Message\s*-{2,}/i.test(l) || /^_{5,}\s*$/.test(l)) break;
    if (/^On .+$/i.test(l) && /wrote:\s*$/i.test(lines[i + 1] ?? "")) break;
    if (/^From:\s.+/i.test(l) && /^Sent:|^Date:/i.test(lines[i + 1] ?? "")) break;
    out.push(l);
  }
  const t = out.join("\n").trim();
  return t || text.trim();
}

function htmlToText(h: string): string {
  return h.replace(/<style[\s\S]*?<\/style>/gi, "").replace(/<br\s*\/?>/gi, "\n").replace(/<\/(p|div|li|tr)>/gi, "\n")
    .replace(/<[^>]+>/g, "").replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'")
    .replace(/\n{3,}/g, "\n\n").trim();
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return new Response("method not allowed", { status: 405 });
  const secret = Deno.env.get("RESEND_WEBHOOK_SECRET");
  const apiKey = Deno.env.get("RESEND_INBOUND_KEY");
  if (!secret || !apiKey) return new Response("not configured", { status: 503 });

  const raw = await req.text();
  if (!(await validSignature(req.headers.get("svix-id") ?? "", req.headers.get("svix-timestamp") ?? "", raw, req.headers.get("svix-signature") ?? "", secret))) {
    return new Response("invalid signature", { status: 403 });
  }
  let evt: { type?: string; data?: { email_id?: string } };
  try { evt = JSON.parse(raw); } catch { return new Response("bad request", { status: 400 }); }
  if (evt.type !== "email.received" || !evt.data?.email_id) return ok();

  const res = await fetch(`https://api.resend.com/emails/receiving/${evt.data.email_id}`, { headers: { Authorization: `Bearer ${apiKey}` } });
  if (!res.ok) return new Response("could not read mail", { status: 502 });   // Resend retries
  const m = await res.json();

  // Auto-replies, bounces and mailing lists never open tickets (avoids mail loops).
  const h: Record<string, string> = {};
  for (const [k, v] of Object.entries(m.headers ?? {})) h[k.toLowerCase()] = String(v).toLowerCase();
  if ((h["auto-submitted"] && h["auto-submitted"] !== "no") || /bulk|junk|list|auto_reply/.test(h["precedence"] ?? "") || h["x-autoreply"] || h["list-id"]) return ok();

  const from = parseAddress(String(m.from ?? ""));
  const text = stripQuoted(String(m.text ?? "") || htmlToText(String(m.html ?? "")));
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { error } = await db.rpc("desk_inbound", {
    p_to: (m.to ?? []).map((a: string) => parseAddress(a).email),
    p_from: from.email, p_name: from.name, p_subject: String(m.subject ?? ""), p_body: text,
    p_message_id: String(m.message_id ?? evt.data.email_id), p_cc: (m.cc ?? []).map((a: string) => parseAddress(a).email),
  });
  if (error) {
    // Unknown inbox, loops and bad senders are dropped quietly; anything else is retried.
    if (["P0002", "22023"].includes(error.code ?? "")) return ok();
    return new Response("error", { status: 500 });
  }
  return ok();
});
